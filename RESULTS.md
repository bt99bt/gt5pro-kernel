# 四版内核的离线兼容性结果

**四版均已编译，均未通过启动前检查。** 这些结果只覆盖 ARM64 候选内核和原厂模块的静态对照。没有在手机上安装 KernelSU、运行容器或测试启动。

| 配置 | 缺少的内核导出 | 已提供但 CRC 不同的符号 | 19 个 BTF 结构中有差异的数量 |
| --- | ---: | ---: | ---: |
| control | 16 | 0 | 3 |
| core | 16 | 0 | 3 |
| isolation | 16 | 535 | 4 |
| docker | 16 | 1,228 | 9 |

三组模块目录合计 1,037 个文件，含跨目录的重复模块。5,621 个不同的导入名中，2,040 个由模块提供，另外 3,581 个按内核导出检查。同名符号只计一次。模块间依赖、加载顺序、签名、厂商二进制内部访问和运行稳定性都需要额外验证。初版符号清单解析遗漏了无缩进条目。修正后内存保护回调的导出与 CRC 均匹配，表格反映修正后的结果。

## 基础源码差异

control 和 core 都缺少同一组 16 个调度接口，涉及 oplus_bsp_sched_ext 和 oplus_bsp_game_opt。原厂启用了 HMBIRD_SCHED。候选树提供 SLIM_SCHED 等其他分支，尚未找到经验证可替代的对应实现。与原厂相比，task_struct 和 rq 都少了 scx 字段，task_group 少了 scx_deadline_idx。三个结构总大小没有变化。核对结构体大小不足以识别这些问题。

core 相比 control 增加了原版 KernelSU、命名空间、BBR 等选项。在所检查的导入符号上未增加版本差异。这只说明 core 是当前更合适的实验起点，仍不可用于手机启动。

## Docker 选项带来的额外差异

isolation 和 core 的功能开关只差 BRIDGE_NETFILTER。启用后，候选树在 skb_ext_id 中增加了一个枚举项，skb_ext 的 chunks 字段从偏移 5 字节变成 6 字节，虽然结构体总大小仍为 8 字节。完整检查新增 535 个符号版本差异。源码见 [skbuff.h](https://github.com/OnePlusOSS/android_kernel_common_oneplus_sm8650/blob/ebdd1643cfdbf719fb59c6573ce0abe6e794a5cc/include/linux/skbuff.h)。

docker 在上述差异之外，还改变了 cgroup、css_set、net、net_device、cfs_rq 等布局。cgroup 控制器会改变按控制器数量分配的数组，IPvlan 带来的 L3 master 支持会增加网络设备字段。不能通过修改版本号或跳过校验解决内存布局问题。

### 独立对象实验

在 net/core/skbuff.o、net/core/dev.o、net/core/sock.o、kernel/fork.o 和 kernel/sched/core.o 中核对 529 个共同导出的 CRC。各行使用相同的 control 参照，计数可能重叠，不能相加。

| 试验 | 变化数 |
| --- | ---: |
| control 或 isolation 关闭网桥过滤 | 0 |
| isolation 原样 | 408 |
| isolation 单独关闭用户、PID、IPC 隔离或高级 TCP 拥塞控制 | 每次 408 |
| 关闭网桥过滤后增加设备和 PID 控制器 | 415 |
| 关闭网桥过滤后增加 CFS 带宽控制 | 55 |
| 关闭网桥过滤后分别增加 nftables、IPVS 或 IPvlan | 每次 407 |

## 后续验证

1. 优先寻找与原厂 HMBIRD 调度分支一致、可审计的源码或同一构建体系配套的模块源码。先让 control 和 core 通过导出、类型及模块检查。
2. 分别验证桥接过滤、资源控制器、NAT 和高级网络驱动对原厂二进制的影响。需要时重编对应驱动并验证加载链。
3. 保留模块版本检查、SELinux 和 Android 验证机制。具备恢复条件并获得用户确认后，再开展临时启动和设备功能测试。
4. 验证 Ubuntu chroot、Docker Engine、Compose、网络和资源限制。单独记录 SysV IPC、IPv6、跨容器隔离和厂商网络管理的限制。
