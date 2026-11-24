# Vortex × GEM 全流程

从 RTL 生成可被 GEM 在 GPU 上仿真的 case（门级网表 + 分区 + 激励 + 黄金），以及参考波形的生成与校验。

---

## 0. 总览

```
Vortex RTL
  └─(sv2v) 展平 Verilog project.v
      └─(yosys) 存储映射 memory_mapped.v
          ├─(DC + aigpdk.db)  → *_gatelevel.gv        ← 交付 case 用这条
          └─(yosys + aigpdk_nomem.lib) → gatelevel.gv ← 备选
              └─ sanitize_names.py → *_clean.gv
                  └─ level_test（查组合环）
                      └─ cut_map_interactive → *.gemparts
                          └─ cuda_test（GPU，cooperative kernel）
                              └─ stim.vcd → out.vcd ↔ expected.vcd
```

工作目录约定：

| 变量 | 本机值 |
|---|---|
| `ROOT` | `/home/eda/proj/test_gem` |
| `GEM` | `/home/eda/proj/gem_study`（带 `$GEM_EXTROM_` 的 fork） |
| `YOSYS` | `$ROOT/tools/oss-cad-suite/bin/yosys`（0.71+50） |
| `PY` | `/home/eda/proj/test_dc/tools/py312/bin/python3` |
| `CC` | `/home/eda/proj/test_dc/tools/mm/envs/gcc12/bin/x86_64-conda-linux-gnu-c++` |
| DC | `/usr/eda/synopsys/syn/X-2025.06-SP3/bin/dc_shell`，license `27080@eda` |

---

## 1. 环境

```bash
export PATH=/usr/eda/synopsys/syn/X-2025.06-SP3/bin:$PATH
export SNPSLMD_LICENSE_FILE=27080@eda
export PATH=/home/eda/proj/test_dc/tools/py312/bin:$PATH   # 系统 python3 是 3.6，gen_config.py 需要 >=3.7
YOSYS=/home/eda/proj/test_gem/tools/oss-cad-suite/bin/yosys
GEM=/home/eda/proj/gem_study/target/release
```

---

## 2. RTL → 展平 Verilog

`project.v` 是 Vortex 构建产出的 sv2v 结果。sv2v 无法折叠 packed union 的 `$bits()`，Yosys 又不认 `union`，先替换成常量：

```bash
cd $ROOT/exp_vortex
$PY fix_union_bits.py project.v project_fixed.v
```

（`kmu_args_t` 在该配置下只有 `kmu_compute_args_t` 使能，宽度 229 bit。）

---

## 3. Yosys 存储映射（RAM → `$__RAMGEM_SYNC_`）

```bash
cd $ROOT/exp_vortex
$YOSYS -s mem_map.ys -l mem_map.log
```

```tcl
read_verilog project_fixed.v
hierarchy -check -top Vortex
proc; opt_expr; opt_dff; opt_clean
memory -nomap
memory_libmap -lib memlib_noasync.txt -logic-cost-rom 100 -logic-cost-ram 100
memory_map
opt_clean -purge
write_verilog -noattr memory_mapped.v
stat
```

检查日志：

- 只应出现 `$__RAMGEM_SYNC_`；出现 `$__RAMGEM_ASYNC_` 说明读端口被判成异步，要改 RTL 或改成寄存器实现；
- `using FF mapping for memory` 表示退回寄存器堆，大容量 RAM 会炸。

产物：`memory_mapped.v`（全芯片约 5.7 MB）。

---

## 4. 逻辑综合

### 4.1 先生成 DC 的库

```bash
cd $ROOT/dc
lc_shell -f lib2db.tcl
# read_lib $ROOT/GEM/aigpdk/aigpdk.lib
# write_lib aigpdk -format db -output $ROOT/dc/aigpdk.db
```

### 4.2 主路线：Design Compiler

```bash
cd $ROOT
export TOP=Vortex
export IN_DEF=$ROOT/exp_vortex/memory_mapped.v
export OUT_PREFIX=$ROOT/dc/vortex2/vortex
dc_shell -f $ROOT/dc/dc_gem.tcl > $ROOT/dc/vortex2/dc_vortex2.log 2>&1
```

`dc/dc_gem.tcl` 要点：

```tcl
set_app_var target_library $ROOT/dc/aigpdk.db
set_app_var link_library  "* $LIB"
read_file -format verilog $IN_DEF
elaborate $TOP; current_design $TOP; link
set_dont_touch [get_cells -hier -filter "ref_name =~ *RAMGEM*"]   # 黑盒不能动
create_clock -name clk -period 2.0 [get_ports clk]
set_fix_multiple_port_nets -all -buffer_constants
compile_ultra -no_seq_output_inversion -no_autoungroup
optimize_netlist -area
write -format verilog -hierarchy -output ${OUT_PREFIX}_gatelevel.gv
report_area > ${OUT_PREFIX}_area.rpt
```

（脚本默认值是 L2 那次：`TOP=VX_l2_top`、`IN_DEF=exp_l2/memory_mapped.v`、`OUT_PREFIX=dc/l2`。）

全芯片结果：`769,749 cell / 88,690 FF / 264 RAMGEM / 243 references`。

### 4.3 备选：Yosys 综合（已跑过，日志在案）

```bash
cd $ROOT/exp_vortex
$YOSYS -s logic_syn.ys -l logic_syn.log
```

```tcl
read_verilog -lib ramgem_bb.v
read_verilog memory_mapped.v
proc
setundef -zero -undriven
hierarchy -check -top Vortex
synth -flatten
delete t:$print
dfflibmap -liberty $ROOT/GEM/aigpdk/aigpdk_nomem.lib
opt_clean -purge
abc -liberty $ROOT/GEM/aigpdk/aigpdk_nomem.lib
opt_clean -purge
techmap
abc -liberty $ROOT/GEM/aigpdk/aigpdk_nomem.lib
opt_clean -purge
write_verilog -noattr gatelevel.gv
stat
```

结果：`682,985 cell / 80,728 DFF / 257 RAMGEM`，876 s，峰值 2.7 GB。L2 版是 `exp_l2/logic_syn.ys`（顶层 `VX_l2_top`）。

---

## 5. 名字消毒 / 检查 / 分区

```bash
$ROOT/dc/vortex2/run_dc_gem.sh $ROOT/dc/vortex2/vortex_gatelevel.gv $ROOT/dc/vortex2/vortex_dc
```

展开：

```bash
$PY $ROOT/exp_l2/sanitize_names.py vortex_gatelevel.gv vortex_gatelevel_clean.gv
grep -c RAMGEM_SYNC vortex_gatelevel_clean.gv        # 264
$GEM/level_test --top-module Vortex vortex_gatelevel_clean.gv > level.log
grep -E "Number of levels|nets without driving" level.log
$GEM/cut_map_interactive --top-module Vortex \
        vortex_gatelevel_clean.gv vortex_dc.gemparts > cutmap.log
```

本次结果：37 层，**63 个 partition**（单 stage），`vortex_dc.gemparts` 41.7 MB。

---

## 6. 构建 GEM

```bash
cd /home/eda/proj/gem_study
export PATH=/home/eda/.cargo/bin:$PATH
export RUSTFLAGS="-C linker=$CC -L /home/eda/proj/test_dc/tools/mm/envs/gcc12/lib"
cargo build --release --bin cut_map_interactive --bin level_test --bin flatten_test
# GPU 侧：cargo build --release --features cuda --bin cuda_test
```

`RUSTFLAGS` 是为了绕开系统 `libstdc++` 太旧（`mt-kahypar` 需要 GLIBCXX_3.4.30）。

---

## 7. 参考波形（Verilator rtlsim）

GEM 只接受非交互测试台，所以参考波形必须由 RTL 仿真一次性录下来。

### 7.1 模型（带 VCD trace）

```bash
cd /home/eda/checkouts/gemvec
export VORTEX_HOME=/home/eda/checkouts/gemvec
export PATH=/home/eda/proj/test_dc/tools/py312/bin:$PATH
export CXX=$CC
export LD_LIBRARY_PATH=/home/eda/proj/test_dc/tools/mm/envs/gcc12/lib:$LD_LIBRARY_PATH
# 用同一份 CONFIGS 重编模型（--trace，UNOPTFLAT 警告不致命）
verilator --build --exe ... --trace --trace-depth 2 -Wno-fatal -Wno-UNOPTFLAT ...
```

三个必须一致：**模型 / runtime / kernel.vxbin 的 CONFIGS**（本次 FPU=STD、L2 开、1 cluster × 1 core × 4 warps × 4 threads）。

### 7.2 跑 sgemm 并 dump

```bash
cd /home/eda/checkouts/gemvec/build/tests/regression/sgemm
LD_LIBRARY_PATH=/home/eda/checkouts/gemvec/build/sw/runtime:... \
VORTEX_DRIVER=rtlsim VCD_FILE=/tmp/sgemm40.vcd \
./sgemm -n 40          # 注意是 "-n 40"，不是 "-n=40"
```

### 7.3 拆成 stim / expected

```bash
cd $ROOT
python3 vortex_sgemm/extract_ref.py vortex_sgemm/vortex.gv /tmp/sgemm40.vcd \
        vortex_sgemm/stim.vcd vortex_sgemm/expected.vcd
```

- 只取 `TOP.rtlsim_shim.vortex` 作用域，按网表顶层端口名/宽度输出；
- 1-bit 且网表写作 `[0:0]` 的端口必须输出成 `x [0:0]`，否则 GEM 的 input_map 匹配不上（会报 `GATESIM_VCDI_MISSING_PI`）；
- `mem_rsp_*` 是录下来的内存响应，属于激励的一部分。

---

## 8. GPU 侧运行

```bash
cd $ROOT/vortex_sgemm
cuda_test --top-module Vortex vortex.gemparts stim.vcd out.vcd 72
#          位置参数：gemparts  stim.vcd  out.vcd  num_blocks=72
```

可选的脚本落盘（排查用）：

```bash
GEM_DUMP_SCRIPT=$ROOT/vortex_sgemm/vortex.blocks.bin \
cuda_test --top-module Vortex vortex.gemparts stim.vcd /tmp/out.vcd 72
# 产出 vortex.blocks.bin（u32 LE）与 vortex.blocks.start（usize/u64 LE）
```

关键日志：

```
# of effective partitions in each stage: [63]
Built script for 72 blocks, reg/io state size 7597, sram size 2162688, script size 2304512
Script hash: 1926172173195464967
```

`num_blocks` 取 **partition 数（63）**或按占用率放大（72）；它是 cooperative launch 的 grid，必须 ≤ 最大共驻留块数（46 SM × 6 块/256 线程 = 276）。

---

## 9. 资源预算

| 量 | 值 |
|---|---|
| 每拍状态 | 7,597 u32 = 30,388 B（与 `num_blocks` 无关） |
| 脚本 | 2,304,512 u32 = 9.2 MB（@ num_blocks=72） |
| SRAM 镜像 | 2,162,688 u32 = 8.65 MB |

```
显存 = 脚本 + SRAM + (cycles+1) × 30,388 B
```

| sgemm | cycles | 状态 | 12 GB 卡 |
|---|---|---|---|
| 8×8 | 4,617 | 134 MiB | ✓ |
| 32×32 | 116,411 | 3.29 GiB | ✓ |
| **40×40（交付）** | **213,716** | **6.05 GiB** | ✓ |
| 48×48 | 353,540 | 10.0 GiB | 边缘 |
| 64×64 | 793,733 | 22.5 GiB | ✗ |

---

## 10. 校验

| 层次 | 方法 | 结果 |
|---|---|---|
| RTL 线 | `extrom_test/sim/run.sh`（Verilator）+ Icarus 交叉比对 | 37 个时间戳、5 个信号，0 mismatch |
| 网表 ↔ RTL | `flatten_test --num-blocks 46` 重放 8×8 的一对 stim/expected | 21/21 访存事务一致（addr/tag/rw，写事务含 data） |
| 脚本一致性 | `Script hash` | `1926172173195464967` |
| 产物完整性 | `sha256sum -c`（REVISION/MANIFEST） | 4 个大件一致 |

CPU 重放命令：

```bash
GEM_DUMP_SCRIPT=$ROOT/vortex_sgemm/vortex.blocks.bin \
$GEM/flatten_test --top-module Vortex --num-blocks 72 \
    vortex_sgemm/vortex.gv vortex_sgemm/vortex.gemparts /tmp/head.vcd /tmp/out.vcd
```

---

## 11. case 目录约定

```
<case>/
  *.gv | *.v        门级网表（顶层 = 网表 top）
  *.gemparts        分区
  *stim*.vcd        激励（只含输入端口）
  expected.vcd      黄金（含输入+输出端口，便于对齐）
  table.bin         可选：EXTROM/ROM 初值
  REVISION          契约、哈希、复现命令
```

现有 case：

| case | 内容 | 规模 |
|---|---|---|
| `extrom_test` | 32-bit `$GEM_EXTROM_` + DFF | 4 个地址、37 个时间戳 |
| `vortex_sgemm` | 全芯片 Vortex + L2，sgemm 40×40 | 460,916 时间戳、6.05 GiB |

---

## 12. 踩过的坑

1. **python3.6**：`gen_config.py` 用了 `from __future__ import annotations`，必须 py312，否则 CONFIGS 为空、编译报 `VX_CFG_PLATFORM_CLOCK_RATE not declared`。
2. **libstdc++**：runtime/app 必须用 conda gcc12 编译，否则 `GLIBCXX_3.4.30 not found`。
3. **VORTEX_HOME**：必须指向实际 checkout，否则 app/kernel 取自另一棵树，与模型 CONFIGS 不一致。
4. **Verilator 警告**：FMA 的 UNOPTFLAT 有 7 条，需要 `-Wno-fatal` 才能出模型。
5. **`-n=40`**：`getopt` 解析成 0，表现为 `vx_buffer_create ... VX_ERR_INVALID_VALUE`（buf_size=0）。
6. **1-bit 端口命名**：VCD 里要带 `[0:0]` 范围，否则 GEM 匹配不到输入。
7. **脚本依赖 num_blocks**：`blocks_data` 长度随分块数变化（46→2,302,208；72→2,304,512），对拍时两边必须用同一个值。
8. **Gitea 推送**：公网走 Cloudflare ~16 KB/s、单请求 ~100 s 超时；LAN 直连 `http://192.168.0.111:3000` 快两个数量级（147 MB 用 9 s）。
