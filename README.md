# GardenCUDA · Jiangnan Garden

**[Explore the render, reference and error map](https://loaff123.github.io/GardenCUDA/)** · [简体中文](#简体中文) · [Timing and accuracy tables](evidence/README.md)

The pavilion, the bamboo and their reflections take 116,121,600 camera samples in this frame. On one RTX 5070, my CUDA renderer took **121.9861 ms** at 1920 × 1080. The supplied CUDA baseline took **624.3568 ms**. That gives **5.118×** using the fastest of five runs for each program.

[![Rendered garden with a stone bridge, bamboo and a pavilion reflected in the pond](docs/garden.png)](https://loaff123.github.io/GardenCUDA/)

The viewer opens on my render. Select **Reference** to compare it with the original or **Error map** to see where the pixels differ. Click to zoom and drag to pan. Switching layers or languages keeps the same crop. The page displays saved GPU results. Open `docs/index.html` directly to use it offline.

## What changed

- [solution.cu](solution.cu) builds a fresh bounding volume hierarchy on the GPU for each call. Large ranges use eight bins on each axis and a surface area cost. One warp finishes each subtree of at most 32 triangles.
- Both child boxes sit together. Closest-hit traversal checks the near side first. Shadow and ambient occlusion queries return on the first valid hit. Two pending children stay in registers. The leaf geometry is contiguous and separate from the materials.
- Each lane traces one sample. Groups of eight reduce within a pixel when the sample count permits. Other counts use a scalar reduction. Both paths retain the given random sequence, light visibility, ambient occlusion and mirror chain. This is software traversal using CUDA C++.

A [diagnostic run](evidence/profile.json) of the baseline measured 146.4 ms building the tree, 2.3 ms uploading, 569.8 ms tracing and 6.5 ms averaging. Those stage barriers affect timing. In exploratory single pairs the packed traversal with a CPU builder took 208.8 ms, the GPU builder version took 168.7 ms, and register stack changes brought that down to about 125 ms. A stackless occlusion experiment took 134.6 ms. Testing fewer triangles per leaf gave no clear advantage. The [experiment log](evidence/experiments.json) records each source hash. Differences of a few percent are inconclusive.

## Measurements and limits

| Same PC, five interleaved pairs | Baseline | GardenCUDA | Ratio |
|---|---:|---:|---:|
| Minimum | 624.3568 ms | 121.9861 ms | 5.118× |
| Median | 631.2622 ms | 122.7564 ms | 5.142× |
| Clean rebuild, minimum | 649.1615 ms | 123.8064 ms | 5.243× |

The grader times wall clock from `render()` through `cudaDeviceSynchronize()`, including uploads and construction. Each process warms up on a different scene. The first runner alternates across pairs. All ten garden images passed, as did the three public boundary cases (zero AO, depth one, all mirrors). The optimized runs each had **804 exception pixels out of 2,073,600**, below the cap of 3,232. RMSE over the remaining pixels was **3.9263 × 10⁻⁵**. The 12 held-out scenes were unavailable. These are public local tests. The 10× target remains unmet. Diagnostic warp clocks suggest divergent AO queries are still expensive. Desktop GPU load and compiler differences can shift the timings.

- [Final checker output](evidence/final/results.json) · [Clean rebuild](evidence/clean/results.json) · [Micro tests](evidence/clean/micro.txt) · [Hardware, flags and SHA-256](evidence/machine.json)
- [Rendered float32 RGB](evidence/garden.f32) · [Reference float32 RGB](数据/expected/expected_01.bin) · [Public input](数据/inputs/input_01.bin)

The last outputs from the candidate, final and clean builds match byte for byte. Both images are little-endian RGB triples in row order from the top left. The checker reads linear values. The gallery uses the same tone curve for both previews. Its heatmap maps the maximum absolute RGB error e to a palette at min(256e, 1) raised to the power ¼. Color saturates at 1/256. Exception thresholds depend on the reference value of each channel.

## Reproduce on Windows

1. Clone this repository or extract its ZIP. The public scene, sample, boundaries and float references are included in `数据/`. No extra asset download is needed.
2. The tested configuration used Windows 11, a Ryzen 5 5600GT (logical processors 0–11), an RTX 5070 with driver 621.47, CUDA Toolkit 13.2.78, MSVC 14.51, Python 3.11 and NumPy 1.26.4. Set `CUDA_PATH` to the toolkit. The runner locates x64 Build Tools with vswhere or reads `VCVARS64`. Ensure Python 3.11 can import NumPy. Pillow is needed only for regenerating the gallery.
3. Run the following from PowerShell in the repository root.

```powershell
.\retest.cmd
```

The launcher creates a local Python environment with system packages if needed. It builds both implementations and a separate double-precision brute-force test in a fresh directory. The original grader and comparison engine run unchanged. Logs and raw outputs go into a new `runs/` subdirectory. Use `.\retest.cmd --quick` for one pair, or `--arch sm_89` for a compatible GPU (untested here).

To compile only the renderer from a configured x64 developer shell, or rebuild the static page assets from the archived floats, use the respective command below.

```powershell
nvcc -O3 -std=c++17 -arch=sm_120 -Xcompiler "/O2 /utf-8 /Zc:preprocessor" -o render.exe grader.cu solution.cu
.\.venv\Scripts\python.exe -B make_gallery.py
```

## 简体中文

**[打开江南园林实测对比页](https://loaff123.github.io/GardenCUDA/?lang=zh)** · [逐轮计时与误差表](evidence/README.md)

这张图里，石桥、水榭和竹影共用了 116,121,600 个相机样本。场景有 176,522 个三角形，分辨率为 1920 × 1080，每像素采样 56 次，环境遮挡采样 1 次，最大深度为 4。同一台 RTX 5070 上，五轮交错测试取双方最短用时，从 **624.3568 毫秒降至 121.9861 毫秒，提速 5.118 倍**。两边中位数之比为 5.142 倍。干净目录重新编译双方得到 5.243 倍，最终浮点图逐字节一致。

[单文件实现](solution.cu) 每次在 GPU 上重建包围盒层次结构。大节点按三轴分箱，小子树交给一个线程束处理。最近命中优先遍历近侧，阴影与环境遮挡遇到首个有效交点便返回。几何和材质分开存放，减少遮挡查询读入的数据。采样序列、反射链与着色公式保持不变。上传、建树、追踪、汇总及末尾同步均计时。

主场景五轮和三组公开边界全部通过。每轮园林有 804 个例外像素，上限 3,232。去掉例外像素后 RMSE 为 3.9263 × 10⁻⁵。未达到 10 倍目标。诊断显示，环境遮挡射线方向分散，遍历仍然耗时。桌面显卡负载会影响测量。12 组隐藏输入未测，不能据此推算官方分数。

- 下载或克隆仓库即可取得 `数据/` 下的公开输入、样例与浮点标准图。按上方配置准备 Windows、CUDA、MSVC、Python 3.11 与 NumPy，在根目录执行 `.\retest.cmd`。它会重编双方，先运行双精度对照小测试和样例，再跑边界和五轮园林。快测用 `.\retest.cmd --quick`。每次结果保存在新的 `runs/` 子目录。
- 离线打开 `docs/index.html`，选择竹叶、檐瓦、石桥或倒影后切换三图，视角保持不变。CUDA 在本机运行，网页只展示计算结果。判图直接读取[实际渲染的浮点原件](evidence/garden.f32)与[标准浮点原件](数据/expected/expected_01.bin)。热图按最大通道绝对误差放大 256 倍后取四次根。安装了 Pillow 的环境可用上面的脚本重新生成页面图片。
- [交付版检查器记录](evidence/final/results.json)和[干净复编记录](evidence/clean/results.json)仅移除了进程编号。各阶段诊断、源码指纹与不同方案的快测数据见 [evidence](evidence/)。

## Credits · 来源与许可

The garden, public data, baseline, grader, headers and comparison code are from [Wendystar0628 / AI-All-Round-Bench at 4731f58](https://github.com/Wendystar0628/AI-All-Round-Bench/tree/4731f58f5000a560d8c518aa84dc560a389ec08b), © 2026 Wendystar. The renderer, tests and gallery were developed here. [MIT license](LICENSE).

园林、公开数据、基线、评测主程序、头文件与判图工具来自上述固定版本。保留原作者署名及 MIT 许可。
