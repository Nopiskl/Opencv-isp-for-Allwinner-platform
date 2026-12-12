# A733 Cedrus 驱动与板上验证

| 目录 | 来源与适用内核 | 解码器 compatible |
| --- | --- | --- |
| [cedrus/](cedrus/) | Nopiskl 的主线向版本。作者说明以 Linux 6.19 时代的媒体接口为目标。 | `allwinner,sun60i-video-engine` |
| [bsp_cedrus/](bsp_cedrus/) | X733MHN AIC8800 测试内核 `6.6.98-cedrus-test #4` 使用的 BSP 驱动。按 MiniMyth2 的 A733 方案回移，并在本板使用 IOMMU 时从打开设备到释放队列持有电源引用。 | `allwinner,sun60i-a733-video-engine` |

主线向驱动的基线为提交 `e596e7311515d4126a96764858dfcfe31cf5cadb` 中的 `VE_drivers/A733/cedrus/`。[上游 A733 子目录](https://github.com/Nopiskl/Allwinner_Drivers/tree/e596e7311515d4126a96764858dfcfe31cf5cadb/VE_drivers/A733) · [原作者的说明](README.md)

## BSP 接入

`bsp_cedrus/` 对应 SDK 中的 `kernel/linux-6.6/drivers/staging/media/sunxi/cedrus/`，包含内核树内构建所用的 Kconfig 和 Makefile。驱动目录以外的配套改动保存在一个以 **SDK 根目录** 为基准的补丁中，涵盖 CCU 门控父时钟、SRAM 控制器、板级 DTS 入口和解码器 DTSI、板级 defconfig，以及构建脚本选择 DTS 的入口。[BSP 平台配套补丁](bsp-platform.patch)

验证所用的 SDK 已集成上述源码和平台改动。在已选好 A733、X733MHN AIC8800、Debian 和 Linux 6.6 的 SDK 根目录，可用下面的命令选择 Cedrus 板级设备树构建内核。

```sh
LICHEE_BOARD_DTS=linux-6.6/board-cedrus.dts ./build.sh kernel
```

## 测试文档与原始记录

测试板运行 Debian 11。H.264 Baseline、H.264 High、HEVC Main 8-bit 和 VP8 样本各运行 10 轮，硬件输出的 NV12 均与软件参考逐字节一致。MPEG-2 的 10 轮输出一致，与软件参考的最大分量差为 2。测试报告记录了原厂对照、首版错帧、电源时序修正、完整命令，以及哪些格式经过了本板验证。[完整测试报告](docs/A733_Cedrus_解码验证.md) · [逐轮结果](docs/decode-results.txt)

板端脚本和 H.264 的 ioctl 跟踪可随本目录单独查看。报告以 SDK 根目录为起点列出原厂源码、Debian 包和构建产物的路径。测试 boot、FFmpeg 程序和码流归档位于该 SDK 的 `out/a733/x733mhn_aic8800/cedrus-test/`。[板端验证脚本](docs/verify-decode.sh) · [H.264 ioctl 跟踪](docs/h264-request.strace.gz)
