# visa-dossier

**把繁琐易错的签证申请材料准备，收敛为可核验、防踩踏、零返工的工程闭环。**

一份面向 GitHub Copilot、Codex、Claude Code、Hermes 等支持 `SKILL.md` 的 Agent 环境的签证材料工程化编排 skill。覆盖从使馆/旅行社原始须知拆解、双模本地进度看板、多会话高清扫描件扇出核验、无水印原件库与送签工作区双轨隔离、红章像素级避让单水印精修、申请表与手签件交叉排雷，到跨平台 UTF-8 双包交付的完整周期。

## 解决的核心痛点

- **长扫描件撑爆上下文**：多本护照、户口簿、房产证逐页转高清图核验时，单会话极易耗尽图像上下文并漏看旋转页、切边或手指遮挡。
- **原件与送签件混杂污染**：直接在唯一扫描件上打满某国专用水印，下次办其他国家签证或日常业务时无干净原件可用。
- **水印要么盖章退件、要么留白被抠**：满屏平铺水印遮挡公章与证件号易被拒收；打在页边空白处又失去防盗用意义。
- **手机扫描漂白切角与扫描仪吃边**：手机扫描 App 自动漂白导致身份证在白底 A4 上丢失四角轮廓；平板/馈纸扫描偏位切掉十年履历表首列而不自知。
- **跨平台压缩包中文乱码**：Windows 默认代码页生成的 `.zip` 在 macOS 或旅行社端解压后文件名乱码、新旧补件混杂难辨。

## 六步工程闭环

1. **须知解析与本地双模工作台**：从原始 `.doc`/`.docx` 须知提取六大类结构化清单，启动零依赖本地看板（兼顾双击离线打开与 `http://127.0.0.1:4580` 实时双向同步 + 中英文在职准假证明在线生成）。
2. **保护主上下文的多会话并行编排**：Phase A 按文件或每 3–4 页扇出只读核验子会话并清理临时渲染图；Phase B 严格拆分「无水印原件归档会话」与「送签水印打包会话」的读写目录边界。
3. **原件永久库与送签工作区双轨隔离**：轨道 A 沉淀无水印调正原件供长期跨国复用；轨道 B 按 `00` 清单 + `01a`/`01b`…`NN` 标准序号独立产出当次送签成品。
4. **高精度 PDF 排版、红章避让单水印与扫描精修**：严格执行免水印/专款水印矩阵；通过像素检测红章与黑框精确 PDF 包围盒，在表格内部空白走廊置入仅 1 条 30°–35° 半透明暗红水印（与红章、姓名、证号 0 像素重叠）；按二代身份证物理尺寸（`242.65 × 153.07 pt`）居中补绘 `0.6pt #C8C8C8` 闭合细框；优选高含金量过签页（如美签十年 B1/B2 触发加拿大 CAN+ 简化通道）。
5. **签证信息表 `.docx` 与手签扫描件交叉排雷**：同时解包审查 `word/document.xml` 与手签扫描 PDF 渲染图，拦截进纸切边、尾页漏扫、“无”字铁律漏填、起止年月反转及跨材料单位/地址颗粒度不一致。
6. **跨平台防乱码双包交付**：生成带 UTF-8 BOM 的 `00_材料清单与递交说明.txt`，用显式 UTF-8 + `/` 分隔符同步输出「全套全量包」与「当轮补件增量包」并自动开包校验。

## 安装

### 方式一：安装为项目级 Skill（推荐用于单次/家庭签证工作区）

在你的签证材料工作区根目录下克隆或复制本仓库到 `.github/skills/visa-dossier`：

```bash
mkdir -p .github/skills
git clone https://github.com/litaohz/visa-dossier.git .github/skills/visa-dossier
```

Windows PowerShell：

```powershell
New-Item -ItemType Directory -Path ".github\skills" -Force | Out-Null
git clone https://github.com/litaohz/visa-dossier.git ".github\skills\visa-dossier"
```

### 方式二：安装为用户全局 Skill

将整个 `visa-dossier` 目录放入所用 Agent 的全局技能目录（如 `~/.copilot/skills/visa-dossier` 或 `~/.codex/skills/visa-dossier`），保持 `SKILL.md`、`references/`、`scripts/` 与 `templates/` 相对路径不变。

### 可选运行依赖

- **本地工作台**：Node.js 18+（零第三方依赖，直接运行 `node templates/tracker-server.js`）。
- **Windows 原生 PDF 渲染、红章测距与 UTF-8 打包**：Windows 10/11 自带 Windows PowerShell 5.1（内置 `Windows.Data.Pdf` WinRT 与 `.NET System.Drawing` / `System.IO.Compression`），无需安装 Python 或 Ghostscript。
- **PDF 合成与单水印叠加脚本**：按需在临时工作目录安装 `pdf-lib`（例如 `npm install --no-save pdf-lib`）。

## 使用示例

**初始化新签证项目与看板**

```text
请按 visa-dossier 技能读取工作区里的旅行社须知文档，拆解夫妻双人申请材料清单，
在当前目录部署双模材料看板并启动本地同步服务，同时帮我生成中英文在职准假证明草稿。
```

**批量核验扫描原件并双轨归档**

```text
这批新扫回来的 PDF 在 `原始扫描件/` 目录。请按 visa-dossier 的多会话扇出规范逐页目视核验，
将调正去瑕后的无水印高清件归档到 `个人证件原件备份/`，再按送签要求生成带避章单水印的送签件。
```

**表格排雷与补件增量打包**

```text
旅行社反馈申请表信息不全且身份证扫描件缺边角。请按 visa-dossier 交叉排查 `.docx` 原表与手签扫描件，
按二代证物理尺寸修复身份证边框并重打避章单水印，最后重新生成全量包和本轮补件包。
```

## 文件结构

```text
visa-dossier/
├── .gitignore
├── LICENSE                              # MIT License
├── README.md                            # 项目定位、六步闭环、安装方式与目录说明
├── SKILL.md                             # 核心编排 Skill（全流程门禁、水印矩阵、按需加载路由）
├── references/
│   ├── multi-session-orchestration.md   # 多会话只读核验扇出与双轨目录隔离协调规范
│   ├── pdf-watermark-and-layout.md      # A4 坐标几何、红章像素框避让算法、身份证补框与 WinRT 渲染配方
│   └── form-and-scan-audit.md           # 签证表(.docx)与手签扫描件交叉排雷清单、CAN+及签证页优选规则
├── scripts/
│   ├── render-pdf-winrt.ps1             # 调用 WinPS 5.1 Windows.Data.Pdf 将 PDF 渲染为高清 PNG
│   ├── measure-red-seals.ps1            # 扫描渲染 PNG 输出红章与黑框在 A4 PDF pt 坐标系下的包围盒 JSON
│   ├── apply-single-watermark.mjs       # 基于 pdf-lib 的单条避章水印叠加与身份证 A4 物理尺寸细框排版
│   └── pack-utf8-zip.ps1                # 显式 UTF-8 + 正斜杠双包（全量包/补件包）打包与自动开包校验
└── templates/
    ├── tracker-server.js                # 零依赖本地双模同步服务（HTML 内嵌状态 + JSON 双写）
    └── dossier-board.html               # 签证材料进度与中英文在职准假证明生成工作台单页模板
```

## 隐私与安全声明

本仓库仅包含通用工程方法论、自动化脚本与纯虚构占位示例（如 `张明 / ZHANG MING`、`E00000000`、`示例科技有限公司`），不包含任何真实申请人材料或个人信息。实际处理个人签证材料时，请始终在本地受控目录执行，切勿将真实证件或状态文件提交至公开代码仓库。

## 许可

[MIT](LICENSE)，由 [litaohz](https://github.com/litaohz) 维护。
