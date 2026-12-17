# 高精度 PDF 排版、红章避让单水印与原生渲染规范

## 1. 标准 A4 坐标系与像素换算几何

在 `pdf-lib` 与标准 PDF 规范中，竖版 A4 页面采用 **左下角为原点 `(0, 0)`**、单位为 **PostScript 点（`1 inch = 72 pt`，`1 mm = 2.83465 pt`）**：

- **竖版 A4 精确尺寸**：宽 $W_{\text{pt}} = 595.28\text{ pt}$（`210 mm`），高 $H_{\text{pt}} = 841.89\text{ pt}$（`297 mm`）。
- **渲染图像像素坐标系**：左上角为原点 `(0, 0)`，设渲染 PNG 宽高为 $(W_{\text{px}}, H_{\text{px}})$。

任意像素点 $(p_x, p_y)$ 映射到 A4 PDF 坐标 $(x_{\text{pt}}, y_{\text{pt}})$ 的精确换算式：

$$x_{\text{pt}} = \frac{p_x}{W_{\text{px}}} \times 595.28, \qquad y_{\text{pt}} = 841.89 - \frac{p_y}{H_{\text{px}}} \times 841.89$$

像素矩形 $[p_{x1}, p_{y1}, p_{x2}, p_{y2}]$（左上到右下）对应的 PDF 包围盒 $[x_{\min}, y_{\min}, x_{\max}, y_{\max}]$：

- $x_{\min} = (p_{x1} / W_{\text{px}}) \times 595.28$，$x_{\max} = (p_{x2} / W_{\text{px}}) \times 595.28$
- $y_{\min} = 841.89 - (p_{y2} / H_{\text{px}}) \times 841.89$，$y_{\max} = 841.89 - (p_{y1} / H_{\text{px}}) \times 841.89$

> **注意页面固有 `/Rotate` 属性**：部分扫描仪生成的 PDF 页面自带 `90` / `180` / `270` 度 `/Rotate` 字典标记。叠加水印或重排前，优先将页面栅格化或归一化写入无旋转标记的标准竖版/横版新页，彻底消除局部坐标系旋转偏移。

---

## 2. 红章像素框检测与主体空白走廊单水印法

### 两种必须杜绝的常见失误

1. **满屏密集平铺水印**：斜向多行水印直接穿过派出所户口专用章、婚姻登记章、不动产登记章或公民身份号码，导致审核员或领馆判定“印章/关键字段辨识受阻”退件。
2. **页外纯白边水印**：把水印打在证件图像以外的 A4 空白页脚，一刀裁切即可剥离成无水印原件，完全丧失防盗用效力，同样会被严谨的代办机构打回重做。

### 工程正解：像素测距 + 内部空白走廊单条斜跨

1. **定位红章包围盒（Red Seal Bounding Boxes）**：
   扫描渲染 PNG 全图像素，满足以下色差判据的像素归入红章候选点：
   $$R - \max(G, B) > 30 \quad \text{且} \quad R > 110$$
   将邻近红点聚类为连通块（过滤掉零星噪点），得到每枚红章在 PDF 坐标系下的禁区包围盒 $S_i = [x_{1i}, y_{1i}, x_{2i}, y_{2i}]$，并外扩安全边距 `10 pt`。

2. **定位证件/表格主体框（Document / Table Interior Box）**：
   扫描深色低饱和度线条像素：
   $$\max(R, G, B) < 90 \quad \text{且} \quad \max(R,G,B) - \min(R,G,B) < 35$$
   提取证件主体或户口簿内框包围盒 $T = [T_{x1}, T_{y1}, T_{x2}, T_{y2}]$。水印锚点必须落在 $T$ 内部（确保斜跨证件底纹/表芯，无法通过外圈裁切去除）。

3. **置入单条半透明暗红水印**：
   - **数量**：每页（或每张证件主体）**仅置入 1 条**，绝不满屏平铺。
   - **配色与透明度**：暗红 `RGB(175, 22, 22)`，不透明度 `alpha ≈ 0.21`（既在彩色底纹上清晰可辨，又温和不刺眼）。
   - **倾角与字号**：旋转角 `30°–35°`（默认 `32°`），字号 `16–20 pt`（视证件版幅微调，二代身份证单卡面可用 `13–15 pt`）。
   - **碰撞检测**：将旋转后的水印文本矩形做旋转包围盒（OBB）与每个外扩红章禁区 $S_i$ 求交；必须在空白走廊（如户口簿中下部空白栏、结婚证内页中部偏左非盖章区、房产证附记空白区）取得 **0 像素重叠**，同时避开姓名与证件号码主行。

直接调用脚本闭环：

```powershell
# 1. 将无水印 PDF 渲染为高清 PNG
pwsh -File scripts/render-pdf-winrt.ps1 -PdfPath "clean.pdf" -OutDir "$env:TEMP\seal_scan" -RenderWidth 1600

# 2. 测量每页红章禁区、表格框与推荐安全锚点
pwsh -File scripts/measure-red-seals.ps1 -ImageDir "$env:TEMP\seal_scan" -OutJson "$env:TEMP\seal_scan\seals.json"

# 3. 叠加单条避章水印（自动校验与红章禁区零碰撞）
node scripts/apply-single-watermark.mjs watermark `
  --input "clean.pdf" `
  --output "watermarked.pdf" `
  --text "仅供办理签证申请使用  他用无效" `
  --seals-json "$env:TEMP\seal_scan\seals.json"

# 4. 重新渲染成品逐页目视复核，通过后清理临时目录
pwsh -File scripts/render-pdf-winrt.ps1 -PdfPath "watermarked.pdf" -OutDir "$env:TEMP\seal_verify" -RenderWidth 1600
```

---

## 3. 手机扫描 App 漂白修复：二代身份证物理尺寸补框法

### 问题机理

许多申请人使用手机扫描 App（开启“文档增亮/白底增强”）拍摄身份证。算法会紧贴卡片边缘裁切并将浅色防伪底纹边缘漂白至 `#FFFFFF`。排到白底 A4 页面上后，身份证四个圆角边界与背景融为一体，旅行社初审极易误判为“身份证拍照不完整、缺边缺角”。

### 精确物理排版配方

中华人民共和国第二代居民身份证法定物理尺寸为 **`85.6 mm × 54.0 mm`**：

- 折算 PDF 标准点尺寸：
  $$\text{宽 } W_{\text{id}} = 85.6 \times \frac{72}{25.4} = \mathbf{242.65\text{ pt}}, \qquad \text{高 } H_{\text{id}} = 54.0 \times \frac{72}{25.4} = \mathbf{153.07\text{ pt}}$$
- **竖版 A4 上下双面居中坐标**：
  - 水平居中起点：$x_0 = (595.28 - 242.65) / 2 = \mathbf{176.315\text{ pt}}$
  - **上方人像面（正面）**：左下角 $(176.32,\ 490.00)\text{ pt}$，覆盖高度 $[490.00,\ 643.07]\text{ pt}$
  - **下方国徽面（反面）**：左下角 $(176.32,\ 240.00)\text{ pt}$，覆盖高度 $[240.00,\ 393.07]\text{ pt}$
- **圆角暗斑修剪与闭合细框**：
  1. 若手机原图四角残留灰黑桌面三角形阴影，先对原图四周向内微裁 `1.2%–1.8%` 去除残余暗角（切勿触碰内部文字与头像）。
  2. 将正反面图像按 `242.65 × 153.07 pt` 绘制后，紧贴每面四周叠画 **`0.6 pt` 宽、色值 `#C8C8C8`（`rgb(0.784, 0.784, 0.784)`）** 的连续实线矩形外框，清晰闭合四角物理边界。
  3. 如为送签带水印版，在人像面左侧空白底纹走廊（避开右侧头像与底部 18 位公民身份号码）及国徽面中右空白处（避开左上国徽）斜置 `13.5 pt` 单条半透明暗红水印；无水印归档版则仅保留干净卡面与 `0.6 pt` 闭合细框。

命令示例：

```powershell
node scripts/apply-single-watermark.mjs id-card-a4 `
  --front "id_front.png" `
  --back "id_back.png" `
  --output "02_张明_身份证正反面_含签证专用水印.pdf" `
  --trim-ratio 0.015 `
  --watermark "仅供办理签证申请使用  他用无效"
```

---

## 4. Windows 无 Python / Ghostscript 环境下的原生高清渲染方案

在未安装 Python、`pypdfium2`、Poppler 或 Ghostscript 的常规 Windows 办公机上，系统内置的 **`Windows.Data.Pdf`** WinRT API 可直接调用底层原生 PDF 引擎完成高分辨率光栅化，但有两个实战陷阱必须规避：

1. **PowerShell 7（`pwsh`）不支持 `ContentType = WindowsRuntime` 类型投影**：必须在底层的 Windows PowerShell 5.1（`powershell.exe`）中加载 WinRT 组件。
2. **命令行参数或管道直接传中文路径易乱码**：跨进程调用 `powershell.exe` 时，若拼接含中文或空格的字符串参数，极易因控制台代码页（CP936 vs UTF-8）损坏路径。

**标准解法（已封装于 `scripts/render-pdf-winrt.ps1`）**：
在任意 Shell 中将待执行的 WinPS 5.1 脚本（内部含 UTF-8 路径字面量）编码为 **UTF-16LE Base64**，通过 `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand <Base64>` 调用，加载 `System.Runtime.WindowsRuntime` 后以 `[System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead` 读取内存流落盘为高清 PNG。
