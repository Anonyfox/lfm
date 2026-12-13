# Office Open XML schemas

The schemas lfm validates every part of its .xlsx, .docx and .pptx files against (design 6.6, layer 3;
`src/xsd.rs`). They are built into the native archive; `build.rs` indexes them and applies the fixes
listed at the end to the built copies. The files here are as published, but for the one change noted
under Microsoft.

All 42 files, 1.1 MB. Downloaded 2026-12-13.

## ECMA-376 Part 4, Transitional Migration Features (5th edition, December 2016)

https://ecma-international.org/wp-content/uploads/ECMA-376-4_5th_edition_december_2016.zip (sha256
`bd25da1109f73762356596918bf5ff8b74a1331642dba5f1c1d1dfc6bed34ecd`), from
https://ecma-international.org/publications-and-standards/standards/ecma-376/, its
`OfficeOpenXML-XMLSchema-Transitional.zip`: `dml-*.xsd`, `pml.xsd`, `sml.xsd`, `wml.xsd`, `vml-*.xsd`
and the `shared-*.xsd` the others import. Left out, since nothing imports them:
`shared-additionalCharacteristics.xsd`, `shared-bibliography.xsd`,
`shared-customXmlDataProperties.xsd`.

## ECMA-376 Part 2, Open Packaging Conventions (5th edition, December 2021)

https://ecma-international.org/wp-content/uploads/ECMA-376-2_5th_edition_december_2021.zip (sha256
`1d489dc491168ea1f9e9a59063acc8dd5f02b4ad1d21aa7ec19ba9a58d020c70`), its
`OpenPackagingConventions-XMLSchema.zip`: `opc-contentTypes.xsd`, `opc-coreProperties.xsd`,
`opc-relationships.xsd` (not `opc-digSig.xsd`: lfm signs nothing).

Both under Ecma's default copyright notice and licence (`ECMA-COPYRIGHT.txt`), which allows copying and
distributing the documents and using them in conforming products.

## Microsoft's extension schemas

From the "Full XML Schemas" appendices of Microsoft's Open Specifications on Microsoft Learn, as they
stood on 2026-12-13: each page's schema text, with the page's no-break-space indentation turned into
spaces (the HTML's rendering; nothing else changed). Microsoft's Intellectual Property Rights Notice
for Open Specifications Documentation, on each page, allows distributing the schemas in an
implementation, with or without modification.

| File | Namespace | Page |
| --- | --- | --- |
| `ms-x14.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2009/9/main` | [MS-XLSX] 5.4, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/0a377581-c743-4ace-bfcd-22f359e70165 |
| `ms-xm.xsd` | `http://schemas.microsoft.com/office/excel/2006/main` | [MS-XLSX] 5.1, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/b0ddba06-ac73-4d3d-a913-8fbe4a56cf28 |
| `ms-x15.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2010/11/main` | [MS-XLSX] 5.3, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/e42bbfd7-2a3d-4308-a4f3-30313fc506b9 |
| `ms-x16.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2014/11/main` | [MS-XLSX] 5.10, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/4fe24a21-6f69-4680-882f-f86b16a69119 |
| `ms-xr.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2014/revision` | [MS-XLSX] 5.15, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/5ba37a83-255b-4e2d-ae7b-b4d14d44ad3a |
| `ms-xr2.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2015/revision2` | [MS-XLSX] 5.16, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/7b729443-d0cd-434e-8d8c-b228f701a55b |
| `ms-xr6.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2016/revision6` | [MS-XLSX] 5.14, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/e47e052c-40d0-43cd-add4-73a220966b69 |
| `ms-xr10.xsd` | `http://schemas.microsoft.com/office/spreadsheetml/2016/revision10` | [MS-XLSX] 5.12, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-xlsx/8a818a7f-92d0-4390-9855-1a484d8f9347 |
| `ms-w14.xsd` | `http://schemas.microsoft.com/office/word/2010/wordml` | [MS-DOCX] 5.1, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-docx/9704b59f-bc49-4618-ac66-41beb82a0d7f |
| `ms-p14.xsd` | `http://schemas.microsoft.com/office/powerpoint/2010/main` | [MS-PPTX] 5.1, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-pptx/cc915728-85a4-46a0-a07c-eb5416a5762e |
| `ms-a14.xsd` | `http://schemas.microsoft.com/office/drawing/2010/main` | [MS-ODRAWXML] 5.1, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-odrawxml/869af0ef-665b-4f28-a596-0917474ede26 |
| `ms-adec.xsd` | `http://schemas.microsoft.com/office/drawing/2017/decorative` | [MS-ODRAWXML] 5.32, https://learn.microsoft.com/en-us/openspecs/office_standards/ms-odrawxml/6146d89f-9146-415b-99e2-39e694b5a980 |

These are the extensions lfm's writers put in `extLst` (validated where the base schema allows any
element there) and what they import. Ignorable extensions (`x14ac`, `w14` attributes and the like) are
removed before validation, so they need no schema.

## W3C and Dublin Core

- `xml.xsd`, the XML namespace (`xml:lang`, `xml:space`): https://www.w3.org/2001/xml.xsd. W3C Software
  and Document Notice and License, https://www.w3.org/copyright/software-license-2023/. Copyright ©
  World Wide Web Consortium.
- `dc.xsd`, `dcterms.xsd`, `dcmitype.xsd`, which the core properties import:
  https://dublincore.org/schemas/xmls/qdc/2003/04/02/ (the files of the same names). Portions of this
  software may use XML schemas Copyright © 2011 DCMI, the Dublin Core™ Metadata Initiative
  (https://dublincore.org/). These are licensed under the Creative Commons 4.0 Attribution license
  (https://creativecommons.org/licenses/by/4.0/).

## Fixes applied when lfm is built (`build.rs`, `SCHEMA_FIXES`)

Microsoft's schemas were written against the first edition of the transitional schemas; three
differences keep them from compiling against the fifth:

- `sml.xsd` gains `ST_Xstring` and `ST_Guid`, and `wml.xsd` gains `ST_OnOff`, `ST_HexColorRGB`,
  `ST_String` and `ST_UnsignedDecimalNumber`, each a restriction of the shared type of the same name
  (where the fifth edition moved them).
- `ms-a14.xsd`: `ST_SaturationAmount` restricts DrawingML's `ST_PercentageDecimal` (an integer) rather
  than `ST_Percentage`, now a union, which admits no range facets.

One makes Excel's own strictness checkable: `sml.xsd`'s `CT_Font` is a sequence in Excel's order
(`b`, `i`, `strike`, `condense`, `extend`, `outline`, `shadow`, `u`, `vertAlign`, `sz`, `color`, `name`,
`family`, `charset`, `scheme`), as the Open XML SDK's schema has it, rather than the transitional
schema's choice in any order. Excel repairs a file whose fonts are out of that order (Go lfm's
excelize output was).
