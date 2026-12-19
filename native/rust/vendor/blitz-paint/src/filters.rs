use blitz_dom::BaseDocument;
use blitz_dom::util::ToColorColor as _;
use style::color::AbsoluteColor;
pub(crate) use style::computed_values::filter::single_value::T as StyloFilter;

use anyrender::filters::{Filter, FilterEffect};
use kurbo::Rect;

/// lfm: `color` is the element's `color`, which a `drop-shadow()` without a colour of its own
/// takes; `dom` holds the SVG `<filter>` elements a `url(#id)` names.
pub(crate) fn convert_filters(
    filters: &[StyloFilter],
    bounds: Rect,
    color: &AbsoluteColor,
    dom: &BaseDocument,
) -> Option<Filter> {
    if filters.is_empty() {
        return None;
    }
    if filters.iter().any(|f| matches!(f, StyloFilter::Url(_))) {
        #[cfg(feature = "svg")]
        return svg::filters(filters, bounds, color, dom);
        #[cfg(not(feature = "svg"))]
        return None;
    }
    #[cfg(not(feature = "svg"))]
    let _ = dom;

    Some(Filter::linear_list(
        filters.iter().filter_map(|f| convert_single_filter(f, color)),
        bounds,
    ))
}

pub(crate) fn convert_single_filter(filter: &StyloFilter, color: &AbsoluteColor) -> Option<FilterEffect> {
    Some(match filter {
        StyloFilter::Blur(radius) => FilterEffect::blur(radius.px()),
        StyloFilter::Brightness(amount) => FilterEffect::brightness(amount.0),
        StyloFilter::Contrast(amount) => FilterEffect::contrast(amount.0),
        StyloFilter::Grayscale(amount) => FilterEffect::grayscale(amount.0),
        StyloFilter::HueRotate(angle) => FilterEffect::hue_rotate(angle.radians()),
        StyloFilter::Invert(amount) => FilterEffect::invert(amount.0),
        StyloFilter::Opacity(amount) => FilterEffect::opacity(amount.0),
        StyloFilter::Saturate(amount) => FilterEffect::saturate(amount.0),
        StyloFilter::Sepia(amount) => FilterEffect::sepia(amount.0),
        StyloFilter::DropShadow(shadow) => FilterEffect::drop_shadow(
            shadow.horizontal.px(),
            shadow.vertical.px(),
            shadow.blur.px(),
            shadow.color.resolve_to_absolute(color).as_color_color(),
        ),
        StyloFilter::Url(_) => return None,
    })
}

/// lfm: a `filter` that names SVG `<filter>`s is one graph: each named filter as usvg builds it
/// for a rectangle the size of the box (the graph an inline drawing with that filter gets), and
/// each function between them over everything drawn so far, since a CSS function has no filter
/// region of its own. A `url()` that names no `<filter>` leaves the element unfiltered, as
/// browsers do.
#[cfg(feature = "svg")]
mod svg {
    use super::*;
    use anyrender::filters::{
        FilterColorSpace, FilterGraphNode, FilterId, FilterInput, FilterInputs, FilterSource,
        color_transformation::ColorMatrix,
    };
    use anyrender_svg::usvg;
    use std::cell::RefCell;
    use std::collections::HashMap;

    thread_local! {
        static BUILT: RefCell<HashMap<String, Option<Filter>>> = RefCell::new(HashMap::new());
    }

    pub(super) fn filters(
        filters: &[StyloFilter],
        bounds: Rect,
        color: &AbsoluteColor,
        dom: &BaseDocument,
    ) -> Option<Filter> {
        let mut graph = Filter::new(bounds);
        let mut output: Option<FilterId> = None;
        let mut region = bounds;
        for f in filters {
            match f {
                StyloFilter::Url(url) => {
                    let named = named(url.url()?.fragment()?, bounds, dom)?;
                    output = Some(append(&mut graph, &named, output));
                    for n in named.nodes() {
                        region = region.union(n.region);
                    }
                }
                _ => {
                    let effect = convert_single_filter(f, color)?;
                    region = Filter::region_for_bounds(region, [&effect]);
                    let inputs = FilterInputs {
                        primary: output.map(FilterInput::Result),
                        secondary: None,
                    };
                    output = Some(graph.add_node(FilterGraphNode {
                        effect,
                        inputs,
                        color_space: FilterColorSpace::Srgb,
                        subregion: region,
                        region,
                    }));
                }
            }
        }
        output.map(|_| graph)
    }

    /// `named`'s primitives added to `graph`, reading `input` (the result so far) where they read
    /// the source; the id of its result.
    fn append(graph: &mut Filter, named: &Filter, input: Option<FilterId>) -> FilterId {
        let mut ids: Vec<FilterId> = Vec::with_capacity(named.nodes().len());
        let mut alpha: Option<FilterId> = None;
        for (k, n) in named.nodes().iter().enumerate() {
            let mut map = |i: &Option<FilterInput>, graph: &mut Filter| -> Option<FilterInput> {
                match (i, input) {
                    (Some(FilterInput::Result(id)), _) => Some(FilterInput::Result(ids[id.0 as usize])),
                    (Some(FilterInput::Source(FilterSource::SourceAlpha)), Some(prev)) => {
                        let id = *alpha.get_or_insert_with(|| {
                            graph.add_node(FilterGraphNode {
                                effect: FilterEffect::ColorMatrix(ColorMatrix::SOURCE_ALPHA),
                                inputs: FilterInputs::single(FilterInput::Result(prev)),
                                color_space: FilterColorSpace::Srgb,
                                subregion: n.region,
                                region: n.region,
                            })
                        });
                        Some(FilterInput::Result(id))
                    }
                    (Some(FilterInput::Source(_)), Some(prev)) => Some(FilterInput::Result(prev)),
                    // The first primitive's implicit input is the source; any other's, the
                    // primitive before it.
                    (None, Some(prev)) if k == 0 => Some(FilterInput::Result(prev)),
                    (None, _) if k > 0 => Some(FilterInput::Result(ids[k - 1])),
                    (other, _) => other.clone(),
                }
            };
            let primary = map(&n.inputs.primary, graph);
            let secondary = map(&n.inputs.secondary, graph);
            ids.push(graph.add_node(FilterGraphNode {
                effect: n.effect.clone(),
                inputs: FilterInputs { primary, secondary },
                ..n.clone()
            }));
        }
        let out = ids[named.output().0 as usize];
        if out == *ids.last().unwrap() {
            out
        } else {
            let last = named.nodes().last().unwrap().region;
            graph.add_node(FilterGraphNode {
                effect: FilterEffect::Offset(kurbo::Vec2::ZERO),
                inputs: FilterInputs::single(FilterInput::Result(out)),
                color_space: FilterColorSpace::Srgb,
                subregion: last,
                region: last,
            })
        }
    }

    /// The graph of the `<filter id>` the document holds, for a box of `bounds`.
    fn named(id: &str, bounds: Rect, dom: &BaseDocument) -> Option<Filter> {
        let node = dom.get_node(dom.get_element_by_id(id)?)?;
        if &*node.element_data()?.name.local != "filter" {
            return None;
        }
        let svg = format!(
            r#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1" height="1"><defs>{}</defs><rect x="{}" y="{}" width="{}" height="{}" filter="url(#{id})"/></svg>"#,
            node.svg_source(),
            bounds.x0,
            bounds.y0,
            bounds.width(),
            bounds.height()
        );
        BUILT.with_borrow_mut(|built| {
            if built.len() > 256 {
                built.clear();
            }
            built.entry(svg).or_insert_with_key(|svg| build(svg)).clone()
        })
    }

    fn build(svg: &str) -> Option<Filter> {
        // An `feImage` reads only a `data:` URL here: never a file.
        let opts = usvg::Options {
            image_href_resolver: usvg::ImageHrefResolver {
                resolve_data: usvg::ImageHrefResolver::default_data_resolver(),
                resolve_string: Box::new(|_, _| None),
            },
            ..usvg::Options::default()
        };
        let tree = usvg::Tree::from_str(svg, &opts).ok()?;
        fn first(g: &usvg::Group) -> Option<Filter> {
            if !g.filters().is_empty() {
                return anyrender_svg::to_anyrender_filter(g.filters());
            }
            g.children().iter().find_map(|n| match n {
                usvg::Node::Group(g) => first(g),
                _ => None,
            })
        }
        first(tree.root())
    }
}
