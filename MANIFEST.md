# 大文件校验值

以下文件已入库（本地 LAN 推送），sha256 用于确认与已知 case 一致。

| 文件 | 大小 | sha256 |
|---|---|---|
| `vortex_sgemm/vortex.gv` | 57 MB | `c4ab2859a256089de9d4afaa0fba50a155fdf0364a225740deb58f8ec2c6a712` |
| `vortex_sgemm/vortex.gemparts` | 42 MB | `c849f4f3b8081c4bb155dd709685d37c94d91215dcae7c3a111a74667f987158` |
| `vortex_sgemm/expected.vcd` | 22 MB | `3492fcbbbd5928d7437fcad9271b479dd7b0f6472434af3584d8fc1ce7153fc2` |
| `vortex_sgemm/stim.vcd` | 5.1 MB | `f3ced4cb46c49ea182df8c088e6ea42819d7c3fb00bb593dcf861ebe428f6cd5` |
| `dc/l2_gatelevel_clean.gv` | 8.4 MB | `bc739ebe94936417d35ff35de2e63f5c0f9b4e3a465da6c5a58e19223b8c3880` |
| `dc/l2_dc.gemparts` | 6.4 MB | `bcb9cbb8573c5a65ef2d681bdfe960d6bffd6d53520ab3a3971b11bc9f9d56c4` |
| `vortex_sgemm/vortex.blocks.bin` | 9.2 MB | `8daa937a9450e310749a5b8d6f5eaeb63bab3805a89929edbf168b8d29766e0f` |
| `vortex_sgemm/vortex.blocks.start` | 584 B | `c00612fefa57aeb6a0e1fd6675712f08a7676e4858bb15854ddb5882a6b9779d` |

未入库的中间产物（可重建，体积大）：`exp_vortex/gatelevel*.gv`、`exp_l2/gatelevel.gv`、
`exp_vortex/vortex_yosys.gemparts`、`exp_*/memory_mapped.v`、`exp_*/project*.v`、
`dc/vortex2/vortex_gatelevel*.gv`、`dc/vortex2/vortex_dc.gemparts`（与本表首行同源）、
DC 的 `.svf` 与 `alib-52/`。
