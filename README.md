# test_gem — Vortex × GEM 实验工作区

把 [Vortex](https://github.com/vortexgpgpu/vortex) GPGPU（含 L2）跑进 NVIDIA GEM 的
GPU 加速 RTL 仿真通道，并产出可复现、可对拍的 case。

完整流程（RTL → 存储映射 → DC/Yosys → 分区 → 参考波形 → GPU 运行）见
[`docs/GEM_VORTEX_FLOW.md`](docs/GEM_VORTEX_FLOW.md)。

相关的 GEM 侧改动（`$GEM_EXTROM_` 原语、`--ext-table`、CPU 参考实现）在另一个仓：
`https://gitea.jianhuaniangzi.fyi/alex/study_gem`（分支 `main`）。

## 流程

```
Vortex RTL
  └─ yosys: proc/memory_libmap          (exp_l2, exp_gem, exp_vortex 的 *.ys)
      └─ DC + aigpdk 门级网表            (dc/*.tcl, dc/vortex2/run_dc_gem.sh)
          └─ cut_map_interactive         → *.gemparts（分区）
              └─ GPU 通道: cuda_test --gemparts --ext-table ...
                  └─ 输入 stim.vcd / 输出 expected.vcd
```

参考波形由 Verilator rtlsim 跑同一 kernel 得到，再由脚本拆成
「激励（11 个顶层输入）」和「黄金（21 个顶层端口）」两份 VCD。

## 目录

| 路径 | 内容 |
|---|---|
| `extrom_test/` | 最小 case：32 位 `$GEM_EXTROM_` + DFF，Verilator 参考线、golden、REVISION |
| `vortex_sgemm/` | 全芯片 Vortex case：sgemm 40×40，213,716 周期，6.05 GiB 状态 |
| `agent/` | `VX_mem_agent`（EXTROM + 64B overlay + 延迟管线）及其 Verilator TB |
| `dc/` | DC 综合脚本与 L2 门级/gemparts；`dc/vortex2/` 是全芯片综合与 cut_map |
| `exp_l2/`、`exp_gem/`、`exp_vortex/` | yosys 存储映射、逻辑综合脚本与日志 |
| 顶层 `*.py` | VCD 抽取/对拍、激励生成工具 |
| `mem_model_tb.*`、`ramgem_sim.v` | GEM 存储原语的 CPU 行为模型与 TB |

大文件策略：`tools/`（oss-cad-suite 4 GB）、`GEM/`（上游仓）、`obj_*`、`alib-52/`、
`*.svf`、以及 case 目录之外的中间网表（`exp_*/*.gv`、`*.gemparts`、`memory_mapped.v`）
不入库；case 目录里必需的 netlist、gemparts、stim/expected 全部入库。

## 关键数字（全芯片 Vortex，sgemm）

| 量 | 值 |
|---|---|
| 门级规模 | 769,749 cell / 88,690 FF / 264 `$__RAMGEM_SYNC_` |
| 分区 | 63（`cut_map_interactive`，单 stage） |
| 脚本 | 2,302,208 u32（9.2 MB） |
| SRAM 镜像 | 2,162,688 u32（8.65 MB） |
| 每拍状态 | 7,597 u32（30,388 B），与 `num_blocks` 无关 |
| 40×40 sgemm | 89,616 instr / 213,716 周期 / 6.05 GiB 状态 |
| 48×48 | 353,540 周期 / 10.0 GiB（12 GB 卡边缘） |
| 64×64 | 793,733 周期 / 22.5 GiB（放不下） |

`num_blocks` 取分区数（63），不是 SM 数（46）：cooperative launch 要求整网格常驻，
多出的 block 只会空转。

## 复现

```bash
# 1) 生成参考波形（Verilator rtlsim + trace），拆成 stim/expected
python3 vortex_sgemm/extract_ref.py vortex_sgemm/vortex.gv ref.vcd \
        vortex_sgemm/stim.vcd vortex_sgemm/expected.vcd

# 2) 小 case 自检（纯 CPU，无需 GPU）
extrom_test/sim/run.sh

# 3) DC 门级 → cut_map
dc/vortex2/run_dc_gem.sh dc/vortex2/vortex_gatelevel_clean.gv dc/vortex2/vortex_dc
```

GPU 通道（在 RTX 4070 / WSL2 一侧）：

```bash
cuda_test --top-module Vortex --gemparts vortex.gemparts \
          stim.vcd --input-vcd-scope gem_top_module \
          out.vcd  --output-vcd-scope gem_top_module 63
```

`stim.vcd` 里的 `mem_rsp_*` 是参考跑记录下来的内存响应（GEM 非交互），DUT 必须复现
同一请求流；两份 case 的等价性已在 CPU 线上验证（见各自的 `REVISION`）。
