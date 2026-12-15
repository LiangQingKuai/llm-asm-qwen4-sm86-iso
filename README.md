# llm.asm · Qwen4-35B-A3B · SM86 预编译引导镜像（Prebuild）

> **TL;DR** — This repo ships the 105 MB bootable skeleton (`base.iso`) of
> [llm.asm](https://github.com/alesha-pro/llm.asm) plus three merge scripts.
> Bring your own GGUF, run one command, get a ~30 GiB UEFI ISO that boots
> Qwen4-35B-A3B on an RTX 3090 with **no OS, no driver, no CUDA** underneath.
> **No model weights are distributed here.** License: MIT (upstream), see
> [NOTICE.md](NOTICE.md) for NVIDIA firmware and model terms.

---

## 这是什么

上游 [llm.asm](https://github.com/alesha-pro/llm.asm) 能把 Qwen4-35B-A3B 跑在裸机 UEFI 上，但自己出镜像要装一整套 Linux 工具链（nasm ≥ 2.16、mtools、xorriso、zstd……），最后一步还只是"把 32 GB 权重拼到 105 MB 骨架后面"。

本仓库把这件重复劳动固化掉：

- 提供**编译好的骨架** `dist/base.iso`（105,234,432 字节，El Torito UEFI，内含 `BOOTX64.EFI` + `GSP.DAT`）
- 提供**三个等价的合并脚本**，你自己下模型、自己拼，几秒钟（受磁盘速度限制）出 29.94 GiB 的可引导 ISO
- **不含**模型权重、**不改**上游任何一行源码

## 硬件与固件要求（先看这个，不满足就别下 32 GB 了）

| 项 | 要求 | 说明 |
|---|---|---|
| GPU | **Ampere SM86：RTX 3090 / 3090 Ti（24 GB）** | 3080（10/12 GB）、3070/3060 显存不够，64K 上下文实测占用 22,398 / 24,576 MiB |
| 内存 | **≥ 48 GB，建议 64 GB** | 上游要求 RAM ≥ 1.5 × (GGUF + PLE)；引导时 20.5 GB + 11.5 GB 要一次性落进**连续** UEFI 内存 |
| 固件 | 纯 UEFI（关闭 CSM / Legacy）、GOP 帧缓冲、VBIOS 支持 FWSEC-FRTS | 目标分辨率 1280×800 |
| 存储 | ISO 29.94 GiB + 权重 31.9 GiB；写入介质 **NTFS / exFAT** | FAT32 单文件上限 4 GiB，放不下 |
| 系统 | 不需要。Linux / Windows / macOS 只用来**拼文件** | 拼完就能拔盘引导 |
| 可选 | Intel `e1000/e1000e` 或 Realtek RTL8168H 网卡 | 引导后可在 `:8080` 提供 OpenAI 兼容 API |

> 笔记本 hybrid 显卡、多 GPU 机器、启用了 CSM 的机器都**不在**支持范围内，强行引导有风险（见 [NOTICE.md](NOTICE.md) §5）。

## 三步出 ISO

### 1. 拿骨架

从本仓库 [Releases](https://github.com/LiangQingKuai/llm-asm-qwen4-sm86-iso/releases/latest) 下载 `base.iso`（105,234,432 字节），核对：

```
sha256  b1e6abef3d493de51ce567f850afedaf4c9d50efc573e9e4542f03db419e610e
```

### 2. 下模型（默认量化 UD-IQ4_XS）

模型页：<https://www.modelscope.cn/models/unsloth/Qwen4-35B-A3B-GGUF/tree/master/UD-IQ4_XS>

需要且只需要这两个文件：

| 文件 | 大小 | SHA-256 |
|---|---|---|
| `Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf` | 20,516,282,464 | `9ac1d6d207656af457571f7acd06896f0af1a71c40cd14ea1c99d2c1d2bd1832` |
| `Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf` | 11,520,258,240 | `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` |

Windows 校验：`certutil -hashfile <文件> SHA256`；Linux/macOS：`sha256sum <文件>`。

- **00002 是 PLE 表**（per-layer embedding，`IQ4_NL`），不是"第二个模型"，**所有量化级别共用同一个 00002**（各量化的哈希完全一致），所以只下一次就够。
- **不要**下 `mmproj-*`（视觉，引擎不支持）、`MTP/mtp-*`、`dflash-*`（外部 drafter，引擎不用；MTP 权重已内嵌在主分片 `blk.40` 里）。

### 3. 合并

三选一，输出字节完全相同（都按上游 `pack_iso.sh` 的布局拼）。

**Windows · 纯 CMD（不需要 Python / PowerShell，仅限 UD-IQ4_XS）**

```bat
merge\merge.bat dist\base.iso ^
    D:\models\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf ^
    D:\models\Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf ^
    E:\llm-asm-x64-sm86.iso
```

`copy /b` 本身能拼 >4 GiB（实测 5 GiB 通过），但它算不了 64 位偏移，所以这个 `.bat` 用**预先生成的超级块** `merge\superblock-iq4xs.bin` + 固定补零长度，并先校验两个分片的字节数，对不上直接拒绝——换成别的量化请用下面两个脚本。

**Windows · PowerShell（任意量化，无需安装任何东西）**

```powershell
.\merge\merge.ps1 -Base .\dist\base.iso `
                  -Shard1 D:\models\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf `
                  -Shard2 D:\models\Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf `
                  -Out E:\llm-asm-x64-sm86.iso
```

Windows PowerShell 5.1 和 PowerShell 7 都验证过，输出哈希与 `merge.py` 一致。

**Linux / macOS / WSL**

```bash
python3 merge/merge.py --base dist/base.iso \
    --shard1 ~/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf \
    --shard2 ~/models/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf \
    --out ~/llm-asm-x64-sm86.iso
```

三个脚本都会：校验 GGUF 魔数 → 算布局 → 检查目标卷空间与文件系统 → 流式写入 → 回读校验超级块与两处 `GGUF` 魔数 → 打印最终大小。

## 校验值与预期大小

| 产物 | 大小 | SHA-256 |
|---|---|---|
| `dist/base.iso` | 105,234,432 | `b1e6abef3d493de51ce567f850afedaf4c9d50efc573e9e4542f03db419e610e` |
| `BOOTX64_QWEN35.EFI`（在 `base.iso` 内） | 724,992 | `e85cc3711f15a62312e900c2c7c8970e368c0686c5015fd9df02587fe1a21be2` |
| `GSP.DAT`（在 `base.iso` 内） | 84,277,400 | `00da3fd9b41db8afd661c9dcec2a32a31d3c14b93e6d7112d4fb3f46876525ce` |
| **最终 ISO（UD-IQ4_XS）** | **32,145,604,608**（29.94 GiB） | 取决于分片，合并脚本会打印 |

最终大小必须**正好**是 32,145,604,608 字节；不是这个数说明分片不对或复制过程出错。

## 拼出来的 ISO 长什么样

```
偏移 0                105,234,432      dist/base.iso（ISO9660 + El Torito UEFI，boot image = /esp.img）
偏移 109,051,904      +4096            ASMLGGUF 超级块 4 KiB
                                        <8sQQQQ = magic, gguf_sz, gguf_off, ple_sz, ple_off（小端）
偏移 109,056,000      20,516,282,464   主分片 GGUF（权重 + 内嵌 MTP blk.40）
偏移 20,625,342,464   11,520,258,240   PLE 分片 GGUF（中间补 4000 字节零，按 4096 对齐）
末尾                  3904 字节零     补齐到 65536 边界
```

引导时 `BOOTX64.EFI` 会遍历所有 `EFI_BLOCK_IO_PROTOCOL` 设备，在**字节偏移 104 MiB** 找 `ASMLGGUF` 魔数，读超级块，然后把两段数据各自流进连续内存。所以：

- 这个布局是**硬编码**的，别用会把 ISO 重新排列的工具写盘；
- 写盘请用 **Rufus 的 DD 模式**、`dd`、或 `Ventoy`（Ventoy 需 raw 写入选项），不要用"ISO→USB 转换"模式；
- 也可以直接把 `base.iso` 挂成虚拟机光驱 + 另一块盘放权重吗？不行——权重必须在这个 ISO 的 104 MiB 之后。

## 常见问题

**为什么不内置模型 / 能不能引导时自动下载？**
不能。引擎里没有任何 TLS 实现（检索过整棵 `00-engine`，零密码学代码），ModelScope 只有 HTTPS；而且加载路径写死为"扫块设备 + 读 104 MiB 处的超级块"，没有下载分支。就算能下，32 GB 还是要全部落进内存，48 GB 内存门槛一点不降。

**能不能只带权重不要骨架？**
反过来可以：上游还有 `pack_usb.sh`，把同样的布局写进 U 盘/SSD 的 GPT 分区 2，直接 dd 到盘上就能引导，不占 ISO 那一份 32 GB。

**3080 / 3070 能用吗？**
架构是 SM86（同一个 kernel 二进制），但显存不够：该模型在 3090 上已用 22.4 GB / 24 GB。8–12 GB 卡会在加载权重阶段失败。

**引导后黑屏 / 卡在 loading？**
按顺序查：CSM 是否关闭 → 是否接了独显输出（不要用核显）→ ISO 是否用整盘 raw 写（用 `xorriso -indev xxx.iso -report_el_torito plain` 能自检）→ 内存是否 ≥ 48 GB。

**能不能用别的量化？**
可以，任何"主分片 + PLE 分片"的组合都行（`merge.ps1` / `merge.py` 自动算偏移）。注意 PLE 分片在所有量化里是同一个文件，只需替换主分片。

## 自行构建 base.iso（不想用别人编译的二进制时）

1. 从 NVIDIA 官方驱动里提取你自己的 `gsp_ga10x.bin`：

   ```bash
   # 610.43.02 的 .run 是 shell stub + zstd 流，zstd 帧起点（本版本）在偏移 160635
   tail -c +160636 NVIDIA-Linux-x86_64-610.43.02.run | zstd -d | tar -x --wildcards '*/firmware/gsp_ga10x.bin'
   sha256sum firmware/gsp_ga10x.bin   # 期望 00da3fd9...6525ce
   ```
   不同驱动版本偏移会变，可以搜 zstd 魔数 `28 B5 2F FD`。

2. 拉上游源码，跑：

   ```bash
   ./tools/rebuild_base_iso.sh /path/to/llm.asm ~/gsp_ga10x.bin out/base.iso
   ```

   需要 nasm ≥ 2.16（Ubuntu 22.04 自带 2.15.05 会报 `unknown warning name: reloc-abs-dword`）、mtools、xorriso、python3。脚本会自动取一个 Qwen3-0.6B 的 `.asmbin` 占位（上游 manifest 要校验它，Qwen35 载荷本身不用）。

## 目录结构

```
dist/base.iso                 编译好的骨架（Release 资产，不经 git 跟踪）
dist/BOOTX64_QWEN35.EFI       同上的裸 EFI，便于核对
merge/merge.bat               纯 CMD 合并（UD-IQ4_XS 专用）
merge/merge.ps1               PowerShell 合并（任意量化）
merge/merge.py                Python 合并（任意量化，跨平台）
merge/superblock-iq4xs.bin    UD-IQ4_XS 的 4 KiB 超级块（给 .bat 用）
tools/gen_superblock.py       为别的量化生成超级块 + .bat 常量
tools/rebuild_base_iso.sh     从上游源码重建 base.iso（Linux/WSL2）
LICENSE                       MIT（含上游版权声明）
NOTICE.md                     第三方组件：NVIDIA 固件、模型许可、工具链
PUBLISHING.md                 维护者备忘：怎么发到 GitHub
```

## 许可与致谢

- 引擎本体：**MIT**，Copyright (c) 2026 Alexey Fateev（[alesha-pro/llm.asm](https://github.com/alesha-pro/llm.asm)）。本仓库只做二进制重打包，未改源码，`LICENSE` 保留上游版权声明。
- `GSP.DAT`：**NVIDIA 专有**固件，原样取自官方驱动，不在 MIT 范围内，详见 [NOTICE.md](NOTICE.md) §2。
- 模型权重：**Apache-2.0**，由使用者自行从 ModelScope 下载，本仓库不分发。
- 本仓库的脚本与文档：MIT。
- 本项目非官方，与上游作者无隶属关系；发现引擎本身的问题请提到[上游 issues](https://github.com/alesha-pro/llm.asm/issues)。
