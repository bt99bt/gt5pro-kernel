# GT5 Pro F.35 (6.1.141) HMBIRD 调度器移植技术记录

## 背景

真我 GT5 Pro F.35 原厂内核（`6.1.141-android14-11-o-g6ed3e67335d5`）启用了 Oplus HMBIRD 调度框架（`CONFIG_HMBIRD_SCHED=y`），其原厂闭源模块 `oplus_bsp_sched_ext.ko` 与 `oplus_bsp_game_opt.ko` 从内核导入 16 个 HMBIRD 符号，并直接访问 `task_struct`、`rq`、`task_group` 中的 `scx` 字段。

OnePlus SM8650 `6.1.141` 开源基线树（`OnePlusOSS/android_kernel_common_oneplus_sm8650@ebdd1643cfdbf719fb59c6573ce0abe6e794a5cc`）未包含这套 HMBIRD 导出与结构体字段。本仓库的补丁 [patches/gt5pro-hmbird-6.1.141.patch](../patches/gt5pro-hmbird-6.1.141.patch) 基于 [ferstar/realme_GT5pro-AndroidV-common-source (`scx` 分支)](https://github.com/ferstar/realme_GT5pro-AndroidV-common-source/tree/392b985b77b1ce7f9082520be71073d5f09243db) 将 HMBIRD 接口移植到 `6.1.141` 基线。

## 关键移植与修复点

1. **BTF 结构体对齐**：
   - 补齐 `task_struct`、`rq`、`task_group` 中的 `scx` 字段，使 19 个核心 BTF 结构体的大小、位偏移与位域宽度和原厂 `boot.img` 完全一致（0 差异）。
   - `iso_masks` 对齐原厂 40 字节 5 字段 `scx_iso_masks` 结构体（依次为 `ex_free`、`exclusive`、`partial`、`big`、`little`），旧版 6.1.75 源码缺少首项 `ex_free`。
2. **KMI 符号保留清单**：
   - GKI 内核默认启用 `CONFIG_TRIM_UNUSED_KSYMS`，会把未在白名单中的新导出裁掉。
   - 补丁新增 `android/abi_gki_aarch64_gt5pro` 列出全部 16 个原厂引用符号，由 [scripts/apply-hmbird.sh](../scripts/apply-hmbird.sh) 合并到构建时的 `$LAB/abi.txt`。
3. **16 项导出符号与 CRC 全部匹配（`core` / `core-device`）**：

| 符号 | 原厂模块要求 CRC | 移植后 `core-device` CRC | 状态 |
| --- | --- | --- | --- |
| `__scx_ops_enabled` | `0x85f027ab` | `0x85f027ab` | 一致 |
| `__tracepoint_android_vh_check_preempt_curr_scx` | `0xd3b224f0` | `0xd3b224f0` | 一致 |
| `__tracepoint_android_vh_get_util` | `0x174e18ef` | `0x174e18ef` | 一致 |
| `__tracepoint_android_vh_hmbird_init_task` | `0x3e2ecc2` | `0x3e2ecc2` | 一致 |
| `__tracepoint_android_vh_hmbird_update_load` | `0x8a22b883` | `0x8a22b883` | 一致 |
| `__tracepoint_android_vh_hmbird_update_load_enable` | `0x22baf67d` | `0x22baf67d` | 一致 |
| `__tracepoint_android_vh_scx_consume_dsq_allowed` | `0x72424a87` | `0x72424a87` | 一致 |
| `__tracepoint_android_vh_scx_cpu_exclusive` | `0x94c00a33` | `0x94c00a33` | 一致 |
| `__tracepoint_android_vh_scx_select_cpu_dfl` | `0xd0e17a3f` | `0xd0e17a3f` | 一致 |
| `__tracepoint_android_vh_tick_nohz_idle_stop_tick` | `0x2171632e` | `0x2171632e` | 一致 |
| `ext_module_loaded` | `0x2d91f265` | `0x2d91f265` | 一致 |
| `hmbird_dir` | `0x947ca90f` | `0x947ca90f` | 一致 |
| `iso_masks` | `0xcb6a4c44` | `0xcb6a4c44` | 一致 |
| `non_ext_task` | `0xfd0701e9` | `0xfd0701e9` | 一致 |
| `scx_get_md_info` | `0x35454d24` | `0x35454d24` | 一致 |
| `task_is_scx` | `0xb3071c68` | `0xb3071c68` | 一致 |

4. **实机 `/proc/hmbird_sched` 去重修复**：
   - 真机首测发现 `oplus_bsp_sched_ext.ko` 加载时会在 `hmbird_sysctrl_init` 中自行注册 5 个节点：`scx_shadow_tick_enable`、`highres_tick_ctrl_dbg`、`cpu7_tl`、`slim_walt` 目录、`slim_freq_gov` 目录。
   - 补丁已从内置 `kernel/sched/hmbird_sched_proc_main.c` 中移除这 5 项重复注册，交由原厂模块接管；真机冷启动后 `dmesg` 零重复注册警告。
5. **说明**：
   - `scx_get_md_info` 的本地崩溃记录 `GT5SCX1` 为轻量 5 条切换历史记录实现，并非 OEM 私有转储解码器。
