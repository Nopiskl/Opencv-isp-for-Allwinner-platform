# X733MHN 上的 A733 Cedrus 解码

在 X733MHN AIC8800、Debian 11 和 BSP Linux 6.6.98 上，已通过 V4L2 Request 解出 H.264、HEVC Main、VP8 和 MPEG-2。前三种编码的测试片与软件解码逐字节一致。MPEG-2 的结果可重复，和软件参考有小幅像素差异。验证把帧读回成线性 NV12，覆盖了应用、内核、VE 和读回缓冲区的完整路径。

## 1. 原厂系统与对照样本

测试对象是 X733MHN AIC8800 的同一块板，同一套 Debian 11 rootfs。四次启动按顺序为原厂 `6.6.98 #2`、首版 `6.6.98-cedrus-test #3`、修正版 `6.6.98-cedrus-test #4`、恢复的原厂 `6.6.98 #2`。后文的 10 轮矩阵和归档的 ioctl 跟踪取自修正版。[逐轮日志及原厂复测](decode-results.txt)

先通过 SSH 核对板上实际配置。原厂内核开启了 Media Controller，关闭了 `CONFIG_STAGING`，运行配置没有启用 `CONFIG_MEDIA_CONTROLLER_REQUEST_API`。设备树的 VE compatible 是 `allwinner,sunxi-cedar-ve`，存在 `/dev/cedar_dev`。`media-ctl -p -d /dev/media0` 给出的驱动是 `sunxi-vin-media`，型号是 `Allwinner Vin`，归属摄像头。

Debian 安装清单给 A733 选择 `libcedarc-dev_2.0.0_arm64.deb`。查询 deb 的 control 字段和板上已安装包，包名为 `libcedarc-dev-2.0.0-arm64`，版本为 `1.0.4`。Allwinner OMX 插件和配置包均为 `1.18.3-1.1`。解包配置文件后，`[omxh264dec]` 的 `core-name` 指向 `/usr/lib/aarch64-linux-gnu/libOmxCore.so`，`component-name` 为 `OMX.allwinner.video.decoder.avc`。这些名称来自包内配置，闭源库内部的调用细节没有推定为源码事实。BSP 安装清单（SDK 中的 `debian/packages/arm64/allwinner-packages.xml`） · OMX 配置 deb（SDK 中的 `debian/packages/arm64/gst-omx-generic1.0/gstreamer1.0-omx-allwinner-config_1.18.3-1.1_arm64.deb`）

准备 160×96、12 fps 的 H.264 Baseline 裸流，共 12 帧，每帧一个 slice。随后用板上 `/usr/bin/ffmpeg` 软件解码为无文件头的 NV12，再用原厂 `h264parse → omxh264dec → videoconvert` 读取同一份码流。原厂 `cedar_dev` 中断从 0 增至 12，两个输出通过 `cmp`。这样在切换内核前就有了一份像素参考和一条已实际工作的原厂链路。

| 核对对象 | 实测结果 |
| --- | --- |
| 输入 `sample.h264` | 14,914 字节，SHA-256 为 `b76583b481e8d9b8f5ce5cd9019e33aa6f82ba1c58917d657661500eed0af4f6` |
| 软件参考与原厂 OMX 输出 | 各 276,480 字节，即 `160 × 96 × 3/2 × 12`。SHA-256 均为 `2ed4f7b371ad0c391fbf1e7c2e52387217b7bcdde11afeb2aa36dde1c2917a65` |

## 2. 按 MiniMyth2 作者的改动回移并制作测试 boot

回移以 MiniMyth2 的 `dc5fbb4` 为基线。作者的 `6055` 补上 VE 的总线时钟父子关系，`6057` 新增 A733 变体和 VCU 复位，`6212` 描述解码器，并通过两个 SRAM section 表达同一个系统控制器里的两项设置。本次独立回移了这三项及其在 6.6 中缺少的前置支持。工作区已有的 `a733_cedrus.patch` 未参与构建或验证。[MiniMyth2 的 A733 集成提交](https://github.com/warpme/minimyth2/commit/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb)

| BSP 位置 | 接入时处理的差异 |
| --- | --- |
| [板级设备树](../bsp-platform.patch#L215) | 将解码器 `&ve` 的 compatible 切换为 `allwinner,sun60i-a733-video-engine`。使用基址 `0x01c0e000`、长度 `0x2000`、原节点的 SPI 49 和 VE_DEC 电源域。使用 BSP 的时钟 ID，PLL_VE0 和解码时钟均设为 600 MHz。保留板上原有的 `iommus = <&mmu_aw 6 1>`。 |
| [CCU](../bsp-platform.patch#L1) | 让 `ve-dec-gate` 以 `ve-ahb-gate` 为父时钟，`ve-dec-mclk` 以 `ve-dec-mbus-gate` 为父时钟，沿用 BSP 的寄存器和写保护方式。 |
| [SRAM 控制器](../bsp-platform.patch#L22) | 新增 A733 控制器匹配和 VE SRAM 选择，按顺序申请设备树中的两项 `allwinner,sram`。第二项申请失败时，释放第一项的占用。 |
| [Cedrus 硬件初始化](../bsp_cedrus/cedrus_hw.c) | 运行时恢复和看门狗复位后，将 `VE + 0x804` 的 bit 0、bit 4 先置位再清零。A733 的模块时钟频率由设备树指定。 |
| [板级 defconfig](../bsp-platform.patch#L193) | 打开 `CONFIG_STAGING`、`CONFIG_STAGING_MEDIA`、`CONFIG_VIDEO_SUNXI` 和 `CONFIG_VIDEO_SUNXI_CEDRUS`，由 Cedrus 的 Kconfig 选中 Media Controller Request API。 |

原厂 Cedar 将 `0x03000000` 映射为 `regs_sys_cfg`，清除 `+0x00` 的 bit 0 和 `+0x04` 的 bit 24。回移后的 `sunxi_sram_claim()` 遍历 `allwinner,sram` 的两项引用，各自配置对应的位并记录占用，返回成功或错误码。作者说明，设备树中 `0x01a00000`（VE）和 `0x00028000`（C）两个 SRAM 窗口的地址沿用了 A523，C 的范围还为避开 A733 的 `SRAM_A2` 作了缩减。两项寄存器操作可以同原厂源码核对，A733 内部的物理 SRAM 数量和这两个窗口的容量未由本次解码验证确定。原厂寄存器映射（SDK 中的 `bsp/drivers/ve/cedar-ve/platforms/ve_plat_sun60iw2.c`） · 原厂寄存器操作（SDK 中的 `bsp/drivers/ve/cedar-ve/cedar_ve.c`） · [MiniMyth2 作者在 6212 中的说明](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/6212-arm64-dts-allwinner-sun60i-a733-Add-video-engine-dec.patch#L13-L19)

构建时从板上原厂内核配置出发，使用 ARM64 GCC 10.3，给测试内核使用独立后缀 `-cedrus-test`。同时编译了匹配的模块，包括这块板重新通过 Wi-Fi 登录所需的 AIC8800 模块。分别编译常规板级设备树和 Cedrus 设备树，并用 `fdtget` 核对解码器 compatible。真机测试另以板上原 boot 内嵌的 DTB 为底，只合入解码器和 SRAM 改动，保留这台板其他外设的运行配置。

板上只有一个 eMMC `boot` 分区，原厂内核也关闭了 kexec。写入前根据分区标签确认目标是 `/dev/mmcblk0p3`，备份并校验该分区的 100,663,296 字节（96 MiB）。测试镜像保留 Android boot header v2、2,048 字节页、内核装载地址 `0x40080000`、DTB 地址 `0x41800000` 和原来的无 ramdisk 布局。每次写入后都校验了刚写入的镜像内容，再重启。原厂分区完整性在第 8 节复核。

测试镜像写入的是从分区起点开始的一段，最终版 `boot-cedrus.img` 长度为 22,896,640 字节，SHA-256 为 `395252c1f257d448f7d65e67852f66582edb73c8e72a42ba260a427007de56d1`。下列命令概括了最终版在板上写入后、重启前的校验。备份摘要、测试镜像摘要、解码像素摘要分别对应不同的数据。

```sh
boot=$(readlink -f /dev/disk/by-partlabel/boot)
test "$boot" = /dev/mmcblk0p3
blockdev --getsize64 "$boot"
cmp -n "$(stat -c %s boot-cedrus.img)" boot-cedrus.img "$boot"
```

## 3. 首版上板和第一次成功解码

首版启动后，内核日志显示 `cedrus 1c0e000.ve` 加入 IOMMU group 0 并注册为 `/dev/video0`。`/dev/media0` 的 driver 和 model 均是 `cedrus`，摄像头 VIN 此时在 `/dev/media1`。解码设备对应设备树的 GIC SPI 49。`/dev/cedar_dev_ve2` 对应独立的原厂 VE2 节点，验证时跟随 `1c0e000.ve` 统计解码中断。

用户态以 FFmpeg 9.0 加 MiniMyth2 的 Request 补丁构建。第一份通用交叉构建引用了 `GLIBC_2.33`，无法在板上 Bullseye 的 glibc 2.31 上运行。随后用这套 Debian 的 rootfs 作 sysroot、以 BSP 6.6 导出的 UAPI 头文件重编。发布的 `ffmpeg-request` 是重编后的 ARM64 程序。验证时单独运行该文件，系统的 `/usr/bin/ffmpeg` 用于软件对照。

强制指定 `-hwaccel v4l2request -hwaccel_output_format drm_prime`，用 `hwdownload,format=nv12` 将帧读回，再加 `-fps_mode passthrough` 保留输入帧数。第一次运行小样本时，日志显示 `Using V4L2 media driver cedrus (6.6.98) for S264`，VE 中断从 0 增至 12，输出的 276,480 字节与原厂和软件参考一致。第一次 1080p H.264 High 和 HEVC Main 也得到相同像素。随后每次重新打开设备、重复解同一个小样本，暴露出首版的问题。

## 4. 从错误帧定位到电源管理时序

首版 `#3` 已经包含上述两项 SRAM 设置。促使我制作 `#4` 的现象，是应用关掉再打开解码器后，同一码流有时会解出不同的像素。两版使用相同的 SRAM 设置，测试没有逐个切换这两个位。

有一次跟踪中，12 帧小样本的输出从第 23,041 字节开始与参考不同，恰好是第二帧的首字节。首版 FFmpeg 仍报告 `0 decode errors`，但 `VIDIOC_DQBUF` 取出的 CAPTURE 缓冲区带有 `V4L2_BUF_FLAG_ERROR`。加入作者的 `0173` 后，FFmpeg 能将驱动标错的帧报告为 `driver decode error`。另外一些 HEVC 和 VP8 运行只在像素对比时暴露差异，后续每次都保留了像素判据。[CAPTURE 错误上报补丁](https://github.com/warpme/minimyth2/blob/7cf81fc7b682ec8852ce031cc1d64ee2878d7147/script/lib/ffmpeg9.0/files/0173-ffmpeg-v4l2request-report-capture-errors.patch)

在同一首版内核、同一码流、同一套带错误上报的 FFmpeg 上，交替执行 `auto → on → auto → on`。每格表示 NV12 与软件参考逐字节相同的运行次数。两次 `on` 阶段在整个小组测试期间让解码器保持有电。首版分组数来自当时的终端记录，随产物保存的 10 轮日志来自修正版。

| 首版电源策略 | H.264 Baseline | HEVC Main | VP8 |
| --- | ---: | ---: | ---: |
| 第一次 `auto` | 1/6 | 2/6 | 4/6 |
| 第一次 `on` | 6/6 | 6/6 | 6/6 |
| 第二次 `auto` | 2/6 | 1/6 | 3/6 |
| 第二次 `on` | 6/6 | 6/6 | 6/6 |
| 每次先恢复 `auto` 并确认已休眠，再于打开设备前上电 | 10/10 | 10/10 | 10/10 |

6.6 Cedrus 原本在 OUTPUT 队列开始串流时调用 `pm_runtime_resume_and_get()`。从归档跟踪可以看到，本次 FFmpeg 在 `VIDIOC_STREAMON` **之前**已经通过 **`VIDIOC_CREATE_BUFS`** 创建压缩输入和解码输出缓冲区，并已导出 CAPTURE 缓冲区。BSP 的 VE 配有 IOMMU，因而需要验证包括建队列、映射缓冲区在内的整个使用期。[6.6 的队列启停](../bsp_cedrus/cedrus_video.c) · [板上 ioctl 原始记录](h264-request.strace.gz)

最终在 A733 变体上增加 `CEDRUS_QUIRK_IOMMU_PM_ON_OPEN`，并在探测时检查 `device_iommu_mapped()`。打开视频节点时取得电源引用，释放队列后归还。重新编译、写入并启动修正版 `#4`，保持 `power/control=auto`。只打开和关闭 `/dev/video0` 即观察到 `suspended → active → suspended`。这确认了上电窗口和修正的效果。具体是哪一级 IOMMU 缓存、寄存器或其他硬件状态造成原始错误，尚未独立定位。[文件打开与关闭路径](../bsp_cedrus/cedrus.c) · [探测条件](../bsp_cedrus/cedrus_hw.c)

以下节选对应 `cedrus_open()`。关闭路径先释放 V4L2 队列，再归还这份电源引用。原有 STREAMON/STREAMOFF 的配对引用仍由流处理代码管理。

```c
if (dev->quirks & CEDRUS_QUIRK_IOMMU_PM_ON_OPEN) {
	ret = pm_runtime_resume_and_get(dev->dev);
	if (ret < 0)
		goto err_free;
}
```

## 5. 修正版的 10 轮像素验证和多 slice 测试

实际运行的脚本先确认 `power/control=auto`，在每一条码流前等待 VE 进入 `suspended`。每一轮分别启动五次 FFmpeg，五条码流轮换，共 10 轮、50 次独立运行。每次强制选择 Request 后端，核对进程退出状态、`Using V4L2 media driver cedrus` 和驱动错误，再比较原始 NV12。H.264 1080p 的 CAPTURE 分配高度为 1088，HEVC 的为 368，输出按裁剪后的可见 1080 行和 360 行比较。[实际运行的板端脚本](verify-decode.sh)

| 编码及输入 | 每次帧数 | 每次可见 NV12 字节数 | 结果 |
| --- | ---: | ---: | --- |
| H.264 Baseline，160×96 | 12 | 276,480 | 10/10 与软件逐字节一致 |
| H.264 High，1920×1080，含 B 帧 | 24 | 74,649,600 | 10/10 与软件逐字节一致 |
| HEVC Main 8-bit，640×360，含 B 帧 | 24 | 8,294,400 | 10/10 与软件逐字节一致 |
| VP8，320×240 | 24 | 2,764,800 | 10/10 与软件逐字节一致 |
| MPEG-2 Main，320×240 | 24 | 2,764,800 | 首次硬件输出留样，其余 9 次均与该样本逐字节一致。与软件参考的差异见下文。 |
| 另测 H.264 High，1280×720，每帧 4 个 slice | 240 | 331,776,000 | 对整段输出作 SHA-256，和独立软件解码的摘要一致。 |

MPEG-2 的硬件和软件 SHA-256 不同。按全部 Y、U、V 的 8-bit 分量统计，2,745,466 个完全相同，19,278 个相差 1，56 个相差 2。即 19,334/2,764,800（约 0.699%）存在差异，最大绝对差为 2，整体 PSNR 为 69.65 dB。多种软件 IDCT 实现也能给出不同的摘要。这里只报告可重复性与实测误差，具体差异来源没有通过硬件内部测量确定。

多 slice 样本独立于上述 10 轮。它是 24 fps 的 10 秒码流，可从归档 H.264 裸流的 slice header 核对到 240 帧、每帧四个 slice，共 960 个。硬件完整输出的 SHA-256 为 `4f63c7be67f0a354172bd902d54d3d13def51e6fd53d48465c9196080c0eb5c0`。五个扩展样本（SDK 中的 `out/a733/x733mhn_aic8800/cedrus-test/streams.tar.gz`） · 独立的最小 H.264 样本（SDK 中的 `out/a733/x733mhn_aic8800/cedrus-test/sample.h264`）

## 6. 从用户态调用一直核对到 VE 中断

在第 5 节的测试跑完后，再对 12 帧单 slice H.264 运行 `strace -f -yy -e trace=openat,ioctl`。按线程配对 strace 的 `unfinished` 与 `resumed` 行后，可还原下列调用。OUTPUT 装入压缩码流，CAPTURE 接收解码结果。[原始跟踪](h264-request.strace.gz)

| 调用或观察 | 12 帧测试中实际发生的事 |
| --- | --- |
| `openat` 和设备探测 | 打开 `/dev/media0` 与 `/dev/video0`，驱动名为 `cedrus`。 |
| `VIDIOC_CREATE_BUFS`、`VIDIOC_EXPBUF` | 两次 `count=0` 查询后，分别创建 4 个 OUTPUT、6 个 CAPTURE 缓冲区，导出 6 次 CAPTURE DMA-BUF。实际创建均发生在两条队列 `STREAMON` 之前。 |
| `MEDIA_IOC_REQUEST_ALLOC` | 分配 4 个可复用的 Request，fd 13、14、15、16。 |
| `VIDIOC_S_EXT_CTRLS` | 共 14 次，其中 2 次做初始化，12 次设定对应 Request 的 H.264 参数。 |
| `VIDIOC_QBUF` 与 `MEDIA_REQUEST_IOC_QUEUE` | OUTPUT 和 CAPTURE 各入队 12 次。4 个 Request fd 各提交 3 次，合计 12 次成功提交。 |
| `VIDIOC_DQBUF` | OUTPUT 和 CAPTURE 各成功取回 12 次。非阻塞轮询还返回过 `EAGAIN`，此次跟踪中的 CAPTURE 帧均未带 `V4L2_BUF_FLAG_ERROR`。 |
| `/proc/interrupts` 与输出 | `1c0e000.ve` 的计数从 **4092 增至 4104**，差值 12。最终 NV12 与软件参考逐字节一致，关闭后 `runtime_status` 回到 `suspended`。 |

内核中，`cedrus_device_run()` 将 Request 的 controls 应用到当前解码任务，调用当前 codec 的 `setup()` 和 `trigger()`。VE 产生中断后，`cedrus_irq()` 读取解码状态并完成 V4L2 缓冲区。FFmpeg 用 `drm_prime` 表示承载帧的 DMA-BUF，然后用 `hwdownload` 将像素复制给 CPU。该次跟踪中打开的设备文件只有上述两个媒体节点，没有打开 GPU、显示节点或 `/dev/cedar_dev`。[解码任务代码](../bsp_cedrus/cedrus_dec.c) · [中断完成路径](../bsp_cedrus/cedrus_hw.c)

## 7. 用原装 Debian 软件交叉验证

板上保留了系统 FFmpeg、GStreamer 和 OMX 包。下表是在相同 Debian rootfs 上分别运行得到的结果，错误码和对应的媒体节点已记录在日志中。[运行日志](decode-results.txt)

| 内核 | 用户态入口 | 观察结果 |
| --- | --- | --- |
| 原厂 `#2` | Allwinner `omxh264dec` | 私有 `cedar_dev` 中断增加 12，最小样本输出与软件一致。 |
| Cedrus `#4` | 带 MiniMyth2 补丁的 `ffmpeg-request` | 明确选中 Cedrus，像素和中断见第 5、6 节。 |
| Cedrus `#4` | Debian `v4l2slh264dec` | 能枚举插件，读取 control 失败，退出码 255，输出 0 字节。 |
| Cedrus `#4` | Debian `v4l2slvp8dec` | 设置 control 失败，退出码 1，输出 0 字节。 |
| 恢复的原厂 `#2` | 同一份 `ffmpeg-request`，强制硬件帧及下载 | 硬件格式初始化失败，命令退出码 218，输出 0 字节。 |

板上的 Debian FFmpeg 4.3.9 没有 `v4l2request` 后端。原装 GStreamer 1.18.4 在测试内核上能列出 `v4l2slh264dec`，实际启动时却在 `VIDIOC_G_EXT_CTRLS` 返回 `EINVAL`，输出 0 字节。1.18.4 的 `gst_v4l2_codec_h264_dec_open()` 查询旧 `V4L2_CID_MPEG_VIDEO_H264_DECODE_MODE/START_CODE`，6.6 Cedrus 使用 `V4L2_CID_STATELESS_H264_DECODE_MODE/START_CODE`，两组 control ID 数值不同。这个错误发生在提交第一帧之前。[GStreamer 1.18.4 的调用](https://github.com/GStreamer/gst-plugins-bad/blob/1.18.4/sys/v4l2codecs/gstv4l2codech264dec.c#L111-L139) [其内置的 control ID](https://github.com/GStreamer/gst-plugins-bad/blob/1.18.4/sys/v4l2codecs/linux/h264-ctrls.h#L29-L30) BSP 的 6.6 UAPI（SDK 中的 `kernel/linux-6.6/include/uapi/linux/v4l2-controls.h`）

VP8 插件的实测失败点是 `VIDIOC_S_EXT_CTRLS`，返回 `EINVAL`。这次只对 H.264 进一步对照了具体 control 的源码定义。Debian 上已有可行的接入方式是保留原厂包、让应用单独使用带 Request 后端的 FFmpeg。本次交付的是独立测试程序。

## 8. 恢复分区、重启并复测原厂栈

测试结束后，将原厂分区备份传回板上并校验，确认文件长度等于分区长度，再以 `dd bs=1M conv=fsync,notrunc` 将原件写回 `/dev/mmcblk0p3`。写后和重启后分别校验整个分区，SHA-256 均为 `2007ea455ca5f358a1e6b1a0d3ad2a6ad77fbc4d920e95078473f43a10889daf`，与测试前相同。通过 Wi-Fi SSH 登录测试板核对，运行内核为原厂 `6.6.98 #2`，解码器 compatible 回到 `allwinner,sunxi-cedar-ve`，`/dev/cedar_dev` 已恢复。板端临时文件及测试内核的模块目录已清理。

直接把很短的裸流尽快送入原厂 OMX 时，恢复后的对照曾在 EOS 前得到 0 帧。以下复测显式指定字节流、AU 对齐和 YV12 输出，并适当放慢这一小段输入。归档的复测中，原厂 `cedar_dev` 中断从 12 增至 24，输出 276,480 字节，与软件参考逐字节一致。这组实验没有单独区分各项管线参数对原厂短片处理的影响。

```sh
gst-launch-1.0 -qe filesrc location=sample.h264 ! h264parse config-interval=-1 ! \
  'video/x-h264,stream-format=byte-stream,alignment=au' ! identity sleep-time=30000 ! \
  omxh264dec ! 'video/x-raw,format=YV12' ! videoconvert ! \
  'video/x-raw,format=NV12' ! filesink location=restored-omx.nv12
cmp reference.nv12 restored-omx.nv12
```

同一份 `ffmpeg-request` 在原厂内核上尝试初始化硬件格式失败，要求 `hwdownload` 的命令以非零状态退出、输出 0 字节。结合测试内核上的 ioctl 跟踪，可以区分两套驱动实际各自走过的路径。

本次 A733 变体启用 8-bit H.264、HEVC、VP8 和 MPEG-2。作者在其 7.3 树还依赖其他补丁实现 VP9、VC-1 和更多输出格式。4K、HEVC Main10、长时间播放、显示及多实例并发均不在本次实测范围内。

## 9. 从 SDK 构建及复现同一套测试

在已选择 A733、`x733mhn_aic8800`、Debian、Linux 6.6 的 SDK 根目录，可以显式选择 Cedrus 的板级设备树。常规构建仍从原厂 `board.dts` 取得解码器 compatible。[板级入口](../bsp-platform.patch#L207) [构建脚本](../bsp-platform.patch#L181)

```sh
LICHEE_BOARD_DTS=linux-6.6/board-cedrus.dts ./build.sh kernel
```

本次真机镜像基于板上运行内核的配置，使用 `6.6.98-cedrus-test` 隔离模块。测试镜像保留了这台板原有 boot 内嵌 DTB 的其他属性，只合入上述解码节点和 SRAM 改动。配套产物在 `out/a733/x733mhn_aic8800/cedrus-test/`，包含测试 boot、安装到 `/lib/modules/` 下的模块归档、ARM64 Bullseye 测试程序 `ffmpeg-request`、`sample.h264` 和测量记录。测试程序以 6.6 导出的用户态头文件、Bullseye 的 glibc、libudev 和 libdrm 构建，只启用了四种视频解码器、裸流/IVF 解复用及原始帧输出。

### 单样本复测

在已经启动测试内核的板上，把 `ffmpeg-request` 和 `sample.h264` 放在同一目录，以下命令可复现最小样本。大型样本的比较同样使用可见帧和原始像素。`-fps_mode passthrough` 保留解码帧数，避免裸流输出时被补帧。

```sh
/usr/bin/ffmpeg -v error -threads 1 -i sample.h264 -vsync 0 \
  -pix_fmt nv12 -f rawvideo -y reference.nv12

./ffmpeg-request -nostdin -hide_banner -loglevel verbose -xerror -threads 1 \
  -hwaccel v4l2request -hwaccel_output_format drm_prime -i sample.h264 \
  -vf hwdownload,format=nv12 -fps_mode passthrough -pix_fmt nv12 \
  -f rawvideo -y cedrus.nv12

cmp reference.nv12 cedrus.nv12
wc -c cedrus.nv12
sha256sum cedrus.nv12
```

期望输出为 276,480 字节，SHA-256 为 `2ed4f7b371ad0c391fbf1e7c2e52387217b7bcdde11afeb2aa36dde1c2917a65`。这个值也与原厂 `omxh264dec` 解同一文件的结果相同。

若要自行生成这段小样本，原验证使用以下编码参数。复核上面的固定摘要时，可以直接使用归档中的码流，避免不同 libx264 版本的编码输出差异。

```sh
/usr/bin/ffmpeg -v error -f lavfi -i testsrc2=size=160x96:rate=12 \
  -frames:v 12 -threads 1 -pix_fmt yuv420p -c:v libx264 -profile:v baseline \
  -x264-params keyint=6:scenecut=0:slices=1 -f h264 -y generated.h264
```

### 用归档样本复现整套矩阵

`streams.tar.gz` 收录其余五个压缩样本。板上使用相同的测试内核、带 Request 补丁的程序、Debian 软件 FFmpeg、Python 3 和 strace。以下命令在存放样本与 `verify-decode.sh` 的测试目录内运行，先生成脚本所需的软件参考，再执行当时用过的脚本。软件 FFmpeg 支持输出到管道，精简的 `ffmpeg-request` 只启用了文件输出协议。测试目录（SDK 中的 `out/a733/x733mhn_aic8800/cedrus-test/`） · 校验清单（SDK 中的 `out/a733/x733mhn_aic8800/cedrus-test/SHA256SUMS`）

```bash
set -euo pipefail
tar xzf streams.tar.gz
/usr/bin/ffmpeg -nostdin -v error -threads 1 -i sample.h264 -vsync 0 \
  -pix_fmt nv12 -f rawvideo -y reference.nv12
for stream in samples/h264-1080p.h264 samples/hevc-main.hevc \
              samples/vp8.ivf samples/mpeg2.m2v; do
  /usr/bin/ffmpeg -nostdin -v error -threads 1 -i "$stream" -vsync 0 \
    -pix_fmt nv12 -f rawvideo -y "$stream.ref"
done
/usr/bin/ffmpeg -nostdin -v error -threads 2 -i samples/h264-720p-4slices.h264 \
  -vsync 0 -pix_fmt nv12 -f rawvideo - | sha256sum > samples/h264-720p-4slices.ref.sha
sh verify-decode.sh | tee repeat.log
```

已归档的 `decode-results.txt` 含修正版逐轮结果、Debian 插件失败信息和原厂恢复结果。`h264-request.strace.gz` 保存了单独跟踪的 12 帧调用。复核历史结果可直接在构建机的产物目录执行 `sha256sum -c SHA256SUMS`，用 `gzip -dc h264-request.strace.gz` 阅读原始记录。

### 取得相同的 FFmpeg 用户态源码

以下命令在空工作目录里下载此次使用的 FFmpeg 发布包，从固定版本的 MiniMyth2 清单选出 14 个补丁，并按作者指定的顺序应用。板端现成的测试程序已包含这些修改。[FFmpeg 9.0 发布包](https://ffmpeg.org/releases/ffmpeg-9.0.tar.xz) [MiniMyth2 FFmpeg 配方](https://github.com/warpme/minimyth2/tree/7cf81fc7b682ec8852ce031cc1d64ee2878d7147/script/lib/ffmpeg9.0)

```sh
set -eu
base=https://raw.githubusercontent.com/warpme/minimyth2/7cf81fc7b682ec8852ce031cc1d64ee2878d7147/script/lib/ffmpeg9.0
curl -fsSLO https://ffmpeg.org/releases/ffmpeg-9.0.tar.xz
echo '7f607a00dd0d28a729d5a4811205812eef01cf6ef6155025febb6f36a9062d52  ffmpeg-9.0.tar.xz' | sha256sum -c -
tar xf ffmpeg-9.0.tar.xz
curl -fsSL "$base/Makefile" -o minimyth-ffmpeg.mk
awk '$1 == "PATCHFILES" && $2 == "+=" && $3 ~ /^(000[1-9]|001[0-3]|0173)-/ {print $3}' \
  minimyth-ffmpeg.mk > patches.list
test "$(wc -l < patches.list)" -eq 14
while read -r name; do
  curl -fsSL "$base/files/$name" -o "$name"
  patch -d ffmpeg-9.0 -p1 < "$name"
done < patches.list
```

编译时使用 BSP Linux 6.6 `make headers_install` 导出的 UAPI，并让 `pkg-config` 找到目标 ARM64 的 libdrm、libudev 开发文件。这次交叉构建用 Debian 11 rootfs 作为 glibc sysroot。下面是测试程序的主要功能选项，交叉编译器、sysroot 和头文件路径按构建环境传入。

```sh
--disable-everything --disable-autodetect --disable-network \
--disable-ffplay --disable-ffprobe --disable-avdevice \
--enable-ffmpeg --enable-pthreads --enable-swscale \
--enable-libdrm --enable-libudev --enable-v4l2-request \
--enable-decoder=h264,hevc,mpeg2video,vp8 \
--enable-hwaccel=h264_v4l2request,hevc_v4l2request,mpeg2_v4l2request,vp8_v4l2request \
--enable-parser=h264,hevc,mpegvideo,vp8 --enable-demuxer=h264,hevc,mpegvideo,ivf \
--enable-encoder=rawvideo --enable-muxer=rawvideo --enable-protocol=file \
--enable-filter=hwdownload,format,scale
```

## 10. 原版 Cedrus、MiniMyth2 与本地 a733_cedrus.patch 的源码差异

原版指 Linux 的开源 V4L2 Request 驱动 Cedrus。BSP 的 6.6.98 是本地补丁的比较基线，Linux v7.3 是 MiniMyth2 集成时的上游基线。全志出厂 Debian 使用的 `/dev/cedar_dev` 属于另一套驱动。核对本地补丁中的 Git blob 标识，五个修改前的文件与未改的 BSP Cedrus 源码逐一匹配，`patch --dry-run --fuzz=0` 也通过。这个检查只验证源码能否应用。下表中的本地补丁行为来自代码阅读。本地补丁（SDK 中的 `a733_cedrus.patch`） · [上游 v7.3 设备匹配表](https://github.com/torvalds/linux/blob/v7.3/drivers/staging/media/sunxi/cedrus/cedrus.c) · [MiniMyth2 的 A733 集成提交](https://github.com/warpme/minimyth2/commit/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb)

原版已经能处理 V4L2 Request。以 H.264 为例，`cedrus_device_run()` 从请求中取 SPS、PPS 和 slice 参数，调用编解码器的 `setup()` 和 `trigger()`，最后由 VE 中断完成缓冲区。6.6.98 和上游 v7.3 的匹配表都没有 A733。MiniMyth2 在已经加入 H616、A523 等补丁的 7.3 树上增加 A733 匹配，让解码器取得这颗 SoC 的硬件资源，继续使用这条逐帧提交路径。[6.6 解码提交代码](../bsp_cedrus/cedrus_dec.c) · [MiniMyth2 的 A733 驱动补丁 6057](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/6057-media-cedrus-Add-Allwinner-A733-support.patch)

| 对照项 | MiniMyth2 的 A733 实现 | 本地 `a733_cedrus.patch` |
| --- | --- | --- |
| 设备匹配 | `6212` 新增 VE 节点，`6057` 匹配 `allwinner,sun60i-a733-video-engine`。节点给出 VE 基址 `0x01c0e000`、长度 `0x2000`、SPI 49、时钟、复位及 VE_DEC 电源域。 | 驱动匹配 `allwinner,sun60i-video-engine`，补丁只改 Cedrus 目录的五个文件。原厂 DTS 的 `allwinner,sunxi-cedar-ve` 和本次回移 DTS 的 compatible 都与它不同。 |
| 时钟 | `6055` 把 AHB、MBUS 总门设成模块门的父时钟。Cedrus 按现有接口取 `ahb/mod/ram`。A733 的 `mod_rate` 留零，DTS 选择 PLL_VE0，并把 PLL 和 VE 都设为 600 MHz。 | 在 Cedrus 里适配 `bus_ve/ve/mbus_ve` 等 BSP 时钟名，另取可选的 `ahb_gate/mbus_gate`，恢复时显式开启。变体向时钟框架请求 624 MHz，补丁没有指定 PLL 父时钟。 |
| SRAM | 保留 `sunxi_sram_claim()`，设备树提供 VE 和 C 两个 section。对应到原厂的寄存器操作，是将同一 SYS_CFG 的 `+0x00 bit 0`、`+0x04 bit 24` 清零。 | 对带 `CEDRUS_CAPABILITY_SUN60I` 的变体跳过 SRAM claim 和 release。这个补丁没有走上述两次 SYS_CFG 配置。 |
| VCU 复位 | 恢复时、看门狗超时复位后，都对 `VE + 0x804` 的 bit 0 和 bit 4 发脉冲。先读取原值，置位再清位，保留其余位。 | 仅在恢复路径向同一寄存器写 `0x11` 再写 `0`。这是整寄存器写入，原有的看门狗复位路径没有补发脉冲。 |
| VE 模式 | `6057` 没有为所有 A733 编码格式统一增加模式位。已有的 VP9 路径按编码格式设置 `VE_MODE` 的 bit 31 和 bit 30。 | 在 `cedrus_engine_enable()` 判断 SUN60I，在选择每种编码的分支之前统一置 `VE_MODE` 的 bit 31、30、10。这里的 `VE_MODE` 是 VE 自身的 `+0x00`，与上面的 SYS_CFG 属于不同寄存器块。 |
| 编码能力 | A733 变体沿用该树 A523 的能力，声明 MPEG-2、H.264、HEVC（含 10-bit 码流）、VP8、VP9、VC-1。VP9 和 VC-1 的实现分别来自已有的 `2433` 和 `2052` 等补丁。 | 声明 MPEG-2、H.264、HEVC（含 10-bit 码流）和 VP8。补丁没有引入 VP9 或 VC-1 后端。 |

在原厂 `sun60iw2p1.dtsi` 中，VE 确实使用 `bus_ve`、`mbus_ve` 等时钟名，所以本地补丁的别名在这块板上有直接对应。MiniMyth2 选择在 CCU 表达门控关系，在设备树表达 SRAM 配置。上游 v7.3 的 SRAM 驱动已经能遍历多项引用，原版 6.6 的实现只解析第 0 项，因此向 6.6 回移时还要补上遍历。作者另外指出，SRAM 窗口地址取自 A523，寄存器写法可以同 A733 原厂代码核对。原厂 VE 节点（SDK 中的 `bsp/configs/linux-6.6/sun60iw2p1.dtsi`） · [CCU 补丁 6055](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/6055-clk-sunxi-ng-a733-Chain-VE-bus-and-MBUS-gates-behind.patch) · [设备树补丁 6212](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/6212-arm64-dts-allwinner-sun60i-a733-Add-video-engine-dec.patch) · [v7.3 的 SRAM claim](https://github.com/torvalds/linux/blob/v7.3/drivers/soc/sunxi/sunxi_sram.c) · [v6.6.98 的 SRAM claim](https://github.com/gregkh/linux/blob/v6.6.98/drivers/soc/sunxi/sunxi_sram.c)

两份代码里还有一个直接合并时会碰到的位号冲突。本地补丁把 `capabilities` 的 `BIT(6)` 命名为 `CEDRUS_CAPABILITY_SUN60I`，用它同时控制 SRAM、时钟、复位和 VE 模式。MiniMyth2 的这一个能力位已经代表 VC-1，A733 特殊复位另记在独立的 `quirks` 字段里。两边的寄存器操作应按功能对照，直接合并这个掩码会混淆芯片识别和编码能力。本地补丁中的能力位（SDK 中的 `a733_cedrus.patch`，第 38–42 行） · [MiniMyth2 的能力位定义](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/2730-media-cedrus-Add-A523-support.patch#L93-L100) · [VP9 模式位补丁 2437](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/2437-media-cedrus-Name-H616-VP9-mode-register-bits.patch)

**对用户态可见的变化。** 6.6.98 原版的 CAPTURE 表有线性 NV12 和平铺的 NV12_32L32。本地补丁额外列出 NV21、YUV420、YVU420，同时设置硬件输出格式。上游 v7.3 已经有这三种格式，所以它们是相对 6.6 的差异。MiniMyth2 的 A733 变体声明能解 10-bit 码流，却没有设置允许 P010、AFBC 输出的能力位，二者应分别核对。项目还另行给 FFmpeg 增加 Request 后端，使应用能够向 Cedrus 提交请求。[6.6.98 格式表](https://github.com/gregkh/linux/blob/v6.6.98/drivers/staging/media/sunxi/cedrus/cedrus_video.c) · [v7.3 格式表](https://github.com/torvalds/linux/blob/v7.3/drivers/staging/media/sunxi/cedrus/cedrus_video.c) · [MiniMyth2 的输出格式筛选](https://github.com/warpme/minimyth2/blob/dc5fbb4bcef84b10bbbb4eeca9ea90e6859466cb/script/kernel/linux-7.3/files/2730-media-cedrus-Add-A523-support.patch) · [FFmpeg 配方](https://github.com/warpme/minimyth2/tree/7cf81fc7b682ec8852ce031cc1d64ee2878d7147/script/lib/ffmpeg9.0)

本地补丁还新增 `VIDIOC_ENUM_FRAMESIZES`，报告宽 16–4096、高 16–2304、步长均为 16。这里有一个源码可见的误报条件。新增回调只用 `if (!fmt)` 拒绝未知格式，但 6.6 的 `cedrus_find_format()` 对查不到的 FourCC 会返回第一个可用格式。在这条回调里，查询不支持的 FourCC 也可能得到一组尺寸。该枚举值不构成对具体流或分辨率的解码验证。本地补丁中的枚举回调（SDK 中的 `a733_cedrus.patch`，第 335–363 行） · [6.6 的格式查找](../bsp_cedrus/cedrus_video.c)

**这块 X733MHN 的验证范围。** 上板的 `#3/#4` 采用 MiniMyth2 的 A733 接入方式，6.6 回移只启用了 MPEG-2、H.264、HEVC 8-bit 和 VP8。`#4` 另加了本板有 IOMMU 时从打开视频设备到释放队列持有电源引用的修正。逐帧对照支持第 5 节中的结果。两种补丁之间未做上板 A/B，也没有逐项验证 624 MHz、跳过 SRAM 或强制写模式位的影响。[回移后的 A733 变体](../bsp_cedrus/cedrus.c) · [板上验证日志](decode-results.txt)
