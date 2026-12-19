# design.machine: measured on unseen groups

551 human pages: real pages of 2019 (Design2Code's 484 from C4, and Wayback snapshots of the home pages of copy.machine's C4 domains) and the owner's production sites (horizon, the shop), each site a group. 125 generated pages: single-file landing pages from two OpenAI models, and the Codex trials' compiled pages, which lfm's rules shaped. Every group is scored by a model fitted without it (10 folds by group); the threshold keeps 1% of unseen human pages above it, and the rates are cross-calibrated: thresholds from the human pages of half the folds, measured on the other half, both ways. The weights of the signals generators are known for are kept at zero or above.

| | flagged |
|---|---|
| human pages, all | 1% of 551 |
| 2019 pages (Design2Code) | 1% of 471 |
| 2019 pages (Wayback) | 0% of 30 |
| production: horizon | 0% of 22 |
| production: shop | 4% of 28 |
| generated pages | 45% of 125 |

Generated pages by source (out of fold):

| source | pages | flagged |
|---|---|---|
| codex-immersive1 | 1 | 0% |
| codex-kit | 1 | 0% |
| codex-kit1 | 1 | 0% |
| codex-site1 | 3 | 0% |
| codex-site3 | 3 | 0% |
| gpt-6.2-sol | 90 | 26% |
| gpt-6.3-astra | 26 | 50% |

Weights of the final fit (standardized features):

| feature | weight | human median |
|---|---|---|
| display-scale | +1.74 | 2.07 |
| eyebrows | +1.28 | 0 |
| mean-saturation | +1.25 | 0.0233 |
| ground | +0.88 | 1 |
| radius | +0.72 | 0 |
| dark | -0.65 | 0.0343 |
| palette | +0.64 | 2.56 |
| saturated | -0.55 | 0.0165 |
| empty-rows | -0.55 | 0.208 |
| flat | -0.41 | 0.505 |
| rounded | +0.37 | 0 |
| weight-contrast | -0.36 | 3 |
| hue-entropy | +0.34 | 0 |
| faces | -0.22 | 2 |
| ramps | +0.04 | 0.0038 |
| glass | +0.03 | 0 |
| violet-blue | +0.00 | 0 |
| blobs | +0.00 | 0 |
| centred | +0.00 | 0.0219 |
| formula | +0.00 | 0 |
| card-rows | +0.00 | 0 |
| repeated-layouts | +0.00 | 0 |
| shadows | +0.00 | 0 |
| gradient-text | +0.00 | 0 |
