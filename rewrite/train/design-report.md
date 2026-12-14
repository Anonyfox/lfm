# design.machine: measured on unseen groups

542 human pages: real pages of 2019 (Design2Code's 484 from C4, and Wayback snapshots of the home pages of copy.machine's C4 domains) and the owner's production sites (horizon, the shop), each site a group. 125 generated pages: single-file landing pages from two OpenAI models, and the Codex trials' compiled pages, which lfm's rules shaped. Every group is scored by a model fitted without it (10 folds by group); the threshold keeps 1% of unseen human pages above it, and the rates are cross-calibrated: thresholds from the human pages of half the folds, measured on the other half, both ways. The weights of the signals generators are known for are kept at zero or above.

| | flagged |
|---|---|
| human pages, all | 1% of 542 |
| 2019 pages (Design2Code) | 1% of 471 |
| 2019 pages (Wayback) | 0% of 21 |
| production: horizon | 0% of 22 |
| production: shop | 4% of 28 |
| generated pages | 48% of 125 |

Generated pages by source (out of fold):

| source | pages | flagged |
|---|---|---|
| codex-immersive1 | 1 | 0% |
| codex-kit | 1 | 0% |
| codex-kit1 | 1 | 0% |
| codex-site1 | 3 | 0% |
| codex-site3 | 3 | 0% |
| gpt-6.2-sol | 90 | 37% |
| gpt-6.3-astra | 26 | 65% |

Weights of the final fit (standardized features):

| feature | weight | human median |
|---|---|---|
| display-scale | +1.62 | 2.08 |
| eyebrows | +1.48 | 0 |
| mean-saturation | +1.08 | 0.0243 |
| ground | +0.81 | 1 |
| radius | +0.77 | 0 |
| empty-rows | -0.73 | 0.208 |
| dark | -0.70 | 0.0335 |
| palette | +0.68 | 2.56 |
| saturated | -0.42 | 0.0168 |
| hue-entropy | +0.31 | 0 |
| rounded | +0.30 | 0 |
| flat | -0.30 | 0.504 |
| weight-contrast | -0.19 | 3 |
| faces | -0.08 | 2 |
| glass | +0.03 | 0 |
| violet-blue | +0.00 | 0 |
| ramps | +0.00 | 0.00287 |
| blobs | +0.00 | 0 |
| centred | +0.00 | 0.0219 |
| formula | +0.00 | 0 |
| card-rows | +0.00 | 0 |
| repeated-layouts | +0.00 | 0 |
| shadows | +0.00 | 0 |
| gradient-text | +0.00 | 0 |
