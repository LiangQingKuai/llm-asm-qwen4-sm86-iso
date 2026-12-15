# NOTICE —— 第三方组件与来源说明

本仓库不是 llm.asm 的官方发布，与上游作者没有隶属关系。这里只放**打包好的引导 ISO 骨架 + 合并脚本**，不含模型权重。

---

## 1. llm.asm —— 引擎本体（MIT）

| 项目 | 内容 |
|---|---|
| 上游 | https://github.com/alesha-pro/llm.asm |
| 版权 | Copyright (c) 2026 Alexey Fateev (alesha-pro) |
| 许可 | MIT（全文见 `LICENSE`，已随本仓库保留） |
| 本仓库关系 | 二进制重打包（prebuild），**未修改任何上游源码** |
| 构建物 | `00-engine/baremetal/build/BOOTX64_QWEN35.EFI`，编译自上游 `main` 分支源码快照（GitHub 网页 Download ZIP 取得），目标 `TARGET=nvidia-ga10x` |

MIT 许可要求：任何再分发都必须保留版权声明与许可全文，因此 `LICENSE` 里的上游版权行不能删。上游对本软件**不作任何担保**，出问题由使用者自担——这条在 `LICENSE` 里原文保留了。

## 2. NVIDIA GSP 固件 —— `GSP.DAT`（专有，另行授权）

`GSP.DAT` 是 NVIDIA 驱动里的 RISC-V 固件 `firmware/gsp_ga10x.bin`，从官方
`NVIDIA-Linux-x86_64-610.43.02.run` 中提取，未做任何修改：

| 项 | 值 |
|---|---|
| 大小 | 84,277,400 字节 |
| SHA-256 | `00da3fd9b41db8afd661c9dcec2a32a31d3c14b93e6d7112d4fb3f46876525ce` |
| CRC32 | `0def2d78` |

**版权归 NVIDIA 所有，不在 MIT 覆盖范围内。** 本仓库把它内嵌进 `base.iso` 只是为了"开箱可引导"，与 linux-firmware 等项目的做法一致（按原样分发、不做逆向、不做修改）。如果你所在司法辖区或你的用途不允许这样分发，请：

- 自己从 NVIDIA 官方驱动里提取（见 README「自行构建 base.iso」），或用
- `tools/rebuild_base_iso.sh` 用你本机的 `gsp_ga10x.bin` 重新生成 `base.iso`。

上游仓库本身**不**分发这个文件（`.gitignore` 里有 `*.bin`），需要使用者自备。

## 3. Qwen4-35B-A3B 模型权重 —— **本仓库不分发**

| 项 | 值 |
|---|---|
| 模型 | Qwen4-35B-A3B（官方：`Qwen/Qwen4-35B-A3B`） |
| 量化分发 | https://www.modelscope.cn/models/unsloth/Qwen4-35B-A3B-GGUF |
| 默认量化 | `UD-IQ4_XS`（两个分片，见 README） |
| 许可 | Apache-2.0（ModelScope 仓库标注 `License: apache-2.0`） |

模型文件由使用者自行下载，许可与合规责任在下载者一侧。本仓库的合并脚本只在本地把用户已下载的文件拼进 ISO，不上传、不二次分发。

## 4. 构建工具链（仅用于生成二进制，不随仓库分发）

| 工具 | 用途 |
|---|---|
| NASM 2.16.03 | 汇编 `loader.asm` → `BOOTX64_QWEN35.EFI`（2.15.05 会因 `-w-reloc-abs-dword` 报错） |
| mtools / dosfstools | 生成 100 MiB FAT32 ESP |
| xorriso 1.5.4 | 生成 El Torito UEFI ISO |
| open-gpu-kernel-modules 610.43.02 | 提取 GA102 BooterLoad / Sigs / GspRmBoot blob（上游 `tests/extract_ga102_blobs.py`） |

## 5. 免责

裸机镜像直接接管 GPU（PCIe BAR0、GSP-RM、GMMU），没有操作系统兜底。以下情况可能损坏硬件或数据，风险自担：

- 在非 SM86 显卡上强行引导；
- 在多 GPU 机器、笔记本 hybrid 显卡、启用了 CSM/legacy 的机器上引导；
- 引导过程中断电。

上游与本仓库均不对任何损坏负责。不要在存有唯一副本数据的机器上做实验。