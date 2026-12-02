# MDK MapView

**简体中文** | [English](README.en.md)

MDK MapView 是一个 Windows 批处理脚本，用于读取 Keil MDK 的 Arm 链接器（`armlink`）MAP 文件，在终端或 µVision 的 **Build Output** 中显示固件的 Flash、RAM 和各目标文件的占用。

运行 [`mdk-mapview.bat`](mdk-mapview.bat) 即可。脚本调用 Windows PowerShell，使用时无需编译脚本或安装额外工具。

## 功能

| 功能 | 输出 |
| --- | --- |
| 逐目标文件统计 | 读取 MAP 中的 `Object Name` 表，显示每个有占用的目标文件的 ROM 和 RAM 字节数 |
| 整体占用 | 显示链接器报告的 `Image ROM` 和 `Image RAM` |
| 内存区域明细 | 列出加载区和执行区的名称、基地址、已用空间、区域容量、占用率和进度条 |
| 自动定位 MAP | 从 Keil 工程配置获取目标的输出名称和 Listing 路径，也可以直接传入 MAP 文件 |

## 命令行用法

在包含脚本的目录中运行，并按实际情况替换示例路径。路径中有空格时保留双引号。

```bat
:: 直接读取 MAP 文件
.\mdk-mapview.bat ".\Listings\Project.map"

:: 从 Keil 工程配置定位 MAP 文件
.\mdk-mapview.bat ".\Project.uvprojx"

:: 传入链接器输出路径，帮助识别多目标工程中的目标
.\mdk-mapview.bat ".\Project.uvprojx" ".\Objects\Project.axf"

:: 当前工作目录恰好有一个 Keil 工程文件时，自动查找
.\mdk-mapview.bat
```

脚本接受 `.uvprojx` 和 `.uvproj` 工程文件。工程模式按目标的 `OutputName` 和 `ListingPath` 查找 MAP，也会读取同名 `.uvoptx` 或 `.uvopt` 中的目标设置。第二个参数用于匹配目标，最终解析的数据来自 `.map`。遇到目标无法唯一确定或使用了自定义 MAP 路径时，可直接传入 MAP 文件。

在命令末尾加 `-s` 可隐藏逐 `.o` 文件明细，保留 `Image ROM`、`Image RAM` 总量和内存区域占用表。

```bat
.\mdk-mapview.bat ".\Listings\Project.map" -s
```

## 在 Keil 构建后自动显示

1. 将 `mdk-mapview.bat` 放到工程文件所在目录。
2. 打开 **Options for Target → Listing**，启用 **Linker Listing**，勾选 **Memory Map** 和 **Size Info**。前者生成内存区域信息，后者生成目标文件明细和镜像大小信息。 [Keil Listing 设置示例](https://www.keil.com/appnotes/files/apnt_316.pdf)
3. 打开 **Options for Target → User → After Build/Rebuild**，勾选一个可用的 **Run** 项，并填入以下命令。 [µVision User 设置](https://www.keil.com/support/man/docs/uv4cl/uv4cl_dg_user.htm)

   ```bat
   .\mdk-mapview.bat "#P" "#L"
   ```

   隐藏逐 `.o` 文件明细时，使用 `.\mdk-mapview.bat "#P" "#L" -s`。

4. 执行一次 **Rebuild**，成功后在 **Build Output** 查看报告。µVision 会把 `#P` 替换为当前工程文件的完整路径，把 `#L` 替换为链接器输出文件的完整路径。 [µVision 参数说明](https://www.keil.com/support/man/docs/uv4cl/uv4cl_ut_keysequence.htm)

## 如何读报告

以下为一次构建的报告节选。

```text
   ROM (B)    RAM (B) Object
       150          0 main.o
       402         68 usb_user_config.o

Image ROM (Code + RO + RW): 4648 B
Image RAM (RW + ZI):       5208 B

Memory region  View  Base           Used Size   Region Size  %age Used  Usage
LR_IROM1       Load  0x08000000        4648 B        256 KB      1.77%  [#...................]
ER_IROM1       Exec  0x08000000        4612 B        256 KB      1.76%  [#...................]
RW_IRAM1       Exec  0x20000000        5208 B         64 KB      7.95%  [##..................]
```

- **目标文件占用**按 `ROM = Code + RO + RW` 和 `RAM = RW + ZI` 计算。`RO` 是只读数据，`RW` 是有初值的读写数据，`ZI` 是零初始化数据。
- **镜像总量**直接取自 MAP 的 `Total ROM Size` 和 `Total RW Size`，使用链接器汇总值。
- **加载区（Load）**表示镜像的存放位置，**执行区（Exec）**表示程序运行时的内存布局。示例中烧录占用看 `LR_IROM1`（4648 B），RAM 占用看 `RW_IRAM1`（5208 B）。`ER_IROM1` 的 4612 B 已包含在该加载区内。 [Arm 链接器文档](https://developer.arm.com/documentation/dui0474/f/image-structure-and-generation/section-placement-with-the-linker?lang=en)
- **区域占用率**用 `Used Size / Region Size` 计算。区域容量未设有效上限时，容量与占用率显示为 `-`。大小可按 1024 整除换算时显示 `KB`、`MB` 或 `GB`，其余显示 `B`。

## 常见问题

| 现象 | 处理方法 |
| --- | --- |
| `MAP not found` | 确认当前目标已启用 **Linker Listing** 并重新构建，或直接传入实际 MAP 路径 |
| `No armlink sizes or regions found` | 确认输入是 `armlink` 生成的 MAP，并启用 **Memory Map** 和 **Size Info** |
| 有区域明细，但缺少逐目标文件占用或镜像总量 | 检查 **Size Info**。启用 LTO 时，也可检查 MAP 中是否还有原始目标文件条目 |
| `Cannot select one target` | 直接传入当前目标的 MAP 路径，或同时提供工程文件与该目标的完整链接器输出路径 |

脚本成功时返回退出码 `0`，遇到输入错误或无法解析报告时返回 `1`。

## 开源许可证

本项目采用 [MIT 许可证](LICENSE)。
