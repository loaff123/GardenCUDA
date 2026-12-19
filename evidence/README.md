# RTX 5070 · 2026-12-19

Wall time in ms, from the call to render through cudaDeviceSynchronize. Separate processes alternate the first runner. The checker uses the two minima. Medians are supplementary.

|Build|Rounds 1–5 (ms)|Min|Median|
|---|---|---:|---:|
|candidate · baseline|633.4680 / 631.8127 / 631.1756 / 630.6711 / 631.7775|630.6711|631.7775|
|candidate · CUDA|124.2814 / 122.6249 / 123.4329 / 122.8755 / 123.4323|122.6249|123.4323|
|candidate · speedup| |5.1431×|5.1184×|
|final · baseline|627.3096 / 624.3568 / 631.2622 / 634.0700 / 636.2631|624.3568|631.2622|
|final · CUDA|126.9775 / 122.8554 / 122.7174 / 121.9861 / 122.7564|121.9861|122.7564|
|final · speedup| |5.1183×|5.1424×|
|clean · baseline|651.1901 / 667.6655 / 667.4852 / 649.1615 / 664.5016|649.1615|664.5016|
|clean · CUDA|129.3453 / 129.8127 / 135.6443 / 142.4303 / 123.8064|123.8064|129.8127|
|clean · speedup| |5.2434×|5.1189×|

## Linear RGB · final build

An exception has at least one channel with absolute error > 0.003 + 0.002 × abs(reference). Exclude those pixels for signed RGB means and pooled RMSE. Each mean must be within ±3e−6 and RMSE ≤ 1e−4. Exception cap = 4b + 20 from the manifest.

|Scene|Exceptions / cap|R mean|G mean|B mean|RMSE|Worst (x,y)|Status|
|---|---:|---:|---:|---:|---:|---|---|
|boundary_01 CUDA 1|28 / 132|-3.001839e-10|-2.311588e-09|9.827276e-09|1.919047e-05|[361, 198]|pass|
|boundary_02 CUDA 1|32 / 148|-1.136076e-08|-2.686827e-08|-4.210500e-08|1.627333e-05|[67, 238]|pass|
|boundary_03 CUDA 1|126 / 524|9.094248e-08|7.303751e-08|2.753294e-08|2.610276e-05|[428, 87]|pass|
|garden baseline 1|803 / 3232|-1.850881e-07|-2.803942e-07|-1.058238e-07|3.906024e-05|[636, 929]|pass|
|garden baseline 2|803 / 3232|-1.850881e-07|-2.803942e-07|-1.058238e-07|3.906024e-05|[636, 929]|pass|
|garden baseline 3|803 / 3232|-1.850881e-07|-2.803942e-07|-1.058238e-07|3.906024e-05|[636, 929]|pass|
|garden baseline 4|803 / 3232|-1.850881e-07|-2.803942e-07|-1.058238e-07|3.906024e-05|[636, 929]|pass|
|garden baseline 5|803 / 3232|-1.850881e-07|-2.803942e-07|-1.058238e-07|3.906024e-05|[636, 929]|pass|
|garden CUDA 1|804 / 3232|-1.855020e-07|-2.835697e-07|-1.029234e-07|3.926264e-05|[636, 929]|pass|
|garden CUDA 2|804 / 3232|-1.855020e-07|-2.835697e-07|-1.029234e-07|3.926264e-05|[636, 929]|pass|
|garden CUDA 3|804 / 3232|-1.855020e-07|-2.835697e-07|-1.029234e-07|3.926264e-05|[636, 929]|pass|
|garden CUDA 4|804 / 3232|-1.855020e-07|-2.835697e-07|-1.029234e-07|3.926264e-05|[636, 929]|pass|
|garden CUDA 5|804 / 3232|-1.855020e-07|-2.835697e-07|-1.029234e-07|3.926264e-05|[636, 929]|pass|

## Development comparisons

Single pairs are exploratory. Variants branch from earlier builds. The reference self-check uses one binary in both slots. Its ratio only reflects noise. Full hashes for every group are in [experiments.json](experiments.json).

|Variant|Pairs|Baseline ms|Test ms|Exceptions|SHA-256 prefix|
|---|---:|---:|---:|---:|---|
|Reference self-check|1|1210.2274|670.1458|803|`f6a9e6662a14`|
|Packed near-first pairs, CPU SAH|1|637.6934|208.7723|805|`6510f60c3f58`|
|Device SAH|1|671.8453|168.7448|804|`19b58fbc597f`|
|FMA slab, register stack top|1|626.2353|131.0933|804|`6dd3af617da1`|
|Six-primitive leaves|1|625.3127|130.4553|803|`e2d6770000f2`|
|Two stack slots, fixed any-hit order, 64 registers|1|625.7680|125.1776|804|`a341c3831585`|
|Threaded any-hit traversal|1|643.4060|134.6237|804|`418cf4ee6144`|
|Warp-per-pixel reduction|1|623.7606|135.6585|804|`7bbdd7cfc415`|
|Camera beam filtering|1|638.3818|146.6179|803|`7bf7fe2e83a7`|
|Deferred leaves|1|658.0530|126.1251|804|`91153e0b6f65`|
|Eight-lane sums and shallow stack|1|628.2925|122.9609|804|`d7297208d1f1`|
|Integer interval comparisons, four-primitive leaves|1|626.4350|124.3699|804|`0c22d4d5a3ae`|
|Single-AO specialization|1|626.3540|124.1362|804|`c0c7f5b89e2d`|
|Selected candidate|1|624.7524|123.0142|804|`079e702c7bcc`|
|Candidate full|5|630.6711|122.6249|804|`079e702c7bcc`|
|Solution full|5|624.3568|121.9861|804|`079e702c7bcc`|
|Clean rebuild|5|649.1615|123.8064|804|`079e702c7bcc`|

The checker JSON files omit only process identifiers. Local raw files are retained in the original run directories. The last output in the candidate, final and clean runs had the same SHA-256. The 12 held-out inputs were unavailable.

五轮计时按两方最小值计算倍率，中位数仅作补充。上下两组为候选版和干净复编，中间一组为交付记录。仅验证公开输入。例外像素从偏差与 RMSE 统计中剔除，最差坐标按左上角为原点、从零起算。开发快测只用于选型，数个百分点的波动不足以区分优劣。
