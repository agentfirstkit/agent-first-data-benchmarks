# afdata 强制使用实验和跨平台补测

在项目根目录使用 **一个入口**。一次只操作一个私有实验目录。普通推理密钥只放在宿主机的独立文件里，权限为 0600。

```sh
B=benchmarks/scripts/run.sh
D=/absolute/path/to/new-run
bash "$B" start "$D" --config /absolute/path/to/config.json --pilot --jobs 8
```

前三题跑完自动核账、判题，生成 `report-zh.md`。打开报告可以看到每题有没有用到 afdata，是否交付、通过，实扣和 BYOK 估算各是多少。

| 操作 | 命令 |
|---|---|
| 准备和校验输入，无推理 | `bash "$B" prepare "$D" --config /absolute/path/to/config.json` |
| 已准备，跑前三题 | `bash "$B" start "$D" --pilot` |
| 已准备，按阶段跑全轮 | `bash "$B" start "$D"` |
| 只看进度 | `bash "$B" status "$D"` |
| 停止派发，等当前会话结算 | `bash "$B" pause "$D"` |
| 从同一目录恢复，保持上次范围 | `bash "$B" resume "$D" --jobs 8` |
| 获准后从前三题扩至全部 41 题 | `bash "$B" resume "$D" --full` |
| 用已核快照离线重建报告 | `bash "$B" report "$D"` |
| 无模型测试 / Apple 容器内真实 Pi 和模拟回复 | `bash "$B" test`、`bash "$B" smoke /absolute/path/to/smoke --config /absolute/path/to/config.json` |

start、resume、native 正式采样和带 --windows-base 的 supplement 可发起付费请求。smoke 用另一个空目录，不读取密钥。它在 Linux 客机内通过原生 Pi CLI 读 Skill、运行 Bash、提交只看帮助的脚本、接收公开反馈、在同一会话改正、判题和核对模拟回执。模拟数据不能续跑成正式实验。

## 一次性配置

```json
{
  "controls": "/absolute/path/to/controls",
  "sdk": "/absolute/path/to/sdk",
  "inputs": "/absolute/path/to/inputs",
  "terminal": "/absolute/path/to/terminal",
  "key_file": "/absolute/path/to/private/inference.key"
}
```

- 按[离线环境准备](portable/agent-cost/README.md#prepare-without-a-model-call)准备已锁定的 Pi 依赖、外部题和终端题输入。SDK 根目录包含 package-lock.json 和 node_modules。宿主机预先准备好 node:26.15.1-trixie-slim 与 rust:1.100.1-trixie 镜像。用共享运行时选择脚本，macOS 首选 Apple container，显式指定可设置 AF_CONTAINER_RUNTIME=apple。选定后不会自动切换。
- controls 使用[参考判题](portable/standard/README.md#离线准备)中的 afdata-linux、agent-first-data 目录和 linux.jsonl。只需 Linux 参考判题，跳过 macOS 文件和命令。采样和判题使用同一份已核验的 Linux 二进制。
- 首次调用保存配置路径、指纹、计划和 Linux Pi 运行包。原始脚本、工具输出、供应商回执和日志只存放在私有目录，禁止上传。报告和状态查询无需密钥或容器。
- 在标准计划中读取题序、模型、固定端点和每会话金额。新目录下按模型冻结独立计划。同一模型的 Unix 和 required 逐题交换先后，每个会话有独立的无网络容器和 Pi 会话。并发数按模型与题目的组合计，默认 8，同一组合的两种条件按顺序执行。每个模型有独立的累计账本。
- 首批每模型 3 题，共 12 个会话，标称 $2.40。全轮按 3、11、41 题检查，共 164 个会话，标称 $32.80。每会话 $0.20，每模型全轮 $16.40。每次回复后结算，达到停止线后不再发下一次请求。刚好到线的提交仍可验收，越线不算通过。**在途回复可能越线，这些金额无法保证硬封顶。** 单次输出上限 65,536 token，会话时限 30 分钟。
- 宿主机检查固定端点、输出上限、工具能力和报价，关闭回退。逐次记录模型用量和金额，每个会话结束后用回执核对实际供应商、费用、思考与缓存。只重试查询回执。若中断时连响应 ID 都未收到，保留 pending.json 并停止，须核清这笔请求后再恢复。普通技术中断保留历史费用，已结束与判错的会话一律不重采。

## 怎样判定实际使用

本实验独立于[可选 Skill 双平台实验](standard-zh.md)。两组使用相同的 Linux 题面和同样的预装工具可用性说明。required 组额外提供 afdata，要求先读 Skill，**每项受支持的数据操作都交给 afdata**，优先用一次调用完成。Shell 负责流程控制和工具不支持的步骤。没有可用操作时要解释具体原因。这个比较同时改变工具和指令，不能推断模型自然采用率。

1. 公开检查在干净的 Linux 客机中运行保存的脚本。没有成功的数据操作就退回，允许在同一会话修复或提出具体例外。查看帮助、版本查询、命令失败、注释或仅在工作区试用均不算。例外说明留在私有会话中待复核，不自动算作已使用。
2. 对所有 required 脚本做独立执行审计，不按源代码是否含有某个字符串筛选。37 道题核对原题及适用变体，4 道外部题核对原始及改布局输入。隐藏检查无反馈。执行成功只证明操作发生过，判断结果是否真正参与任务还需检查脚本。
3. 分开列出正式交付、严格通过、实际使用、使用且通过、例外、缺失审计和全组费用。全部样本都保留。若一款模型没有任何正式交付的脚本成功使用 afdata，或有会话未交付，暂停该模型扩样。另一款模型独立判断。
4. 每次检查保留独立的 results-N 快照，核对快照后更新报告。只在同一模型两组都严格通过的题上比较用量和费用。费用档使用真实累计费用。主报告只统计 Linux，跨平台补测单独出表。

## 同一段题目在三个系统内独立运行

已有 Linux 试跑目录 `$D` 时，可以在新目录登记一段连续题号。以下示例只做离线准备，包含参考脚本验收、工具调用审计和真实 Pi 接收模拟回复的自测。默认沿用试跑程序。测试新版本时，在首次命令中加 `--builds DIR`，该目录应包含同版 `afdata-linux`、`afdata-mac` 和 `windows-check --prepare` 的构建结果。

```sh
N=/absolute/path/to/new-native-range
bash "$B" native "$N" --source "$D" --windows-base "Windows 11 ARM test" --tasks 4 13 --jobs 8 --smoke
```

| 操作 | 命令 |
|---|---|
| 冻结计划和校准判题，跳过 Pi 自测 | 将首次命令的 `--smoke` 换为 `--prepare` |
| 复验，不发起推理 | `bash "$B" native "$N" --smoke` |
| 启动或继续采样，完成后自动判题并生成报告 | `bash "$B" resume "$N" --jobs 8` |
| 查看自测、提交、账单和判题进度 | `bash "$B" status "$N"` |
| 停止派发，等待在途会话结算 | `bash "$B" pause "$N"` |
| 全部完成后离线重建报告 | `bash "$B" report "$N"` |

- `--tasks FIRST LAST` 按原计划从 1 开始计数，包含两端，保留原题序、条件轮换和会话编号。缺少任一平台的参考解会停止准备。新目录冻结当前 Skill、各平台的程序和判题输入。续跑沿用原范围，不合并试跑成绩。
- Linux 用 Apple container 中的 Bash，macOS 用 Tart 中的 Zsh，Windows 用 UTM 中的 Windows PowerShell 5.1。Pi 在各自系统里独立编写、运行和修复脚本。对照组不提供 afdata，工具组要求用 afdata 完成所有支持的数据操作。每题、模型、系统和条件各一次。第 4–13 题共 10 × 2 款模型 × 3 个系统 × 2 组，计 120 个会话。每会话 $0.20，标称 $24.00，最后一条回复可能越线。
- `--jobs` 是三平台共享的并发上限，默认 8，按 Linux、macOS、Windows 分配 2、3、3。同一平台同题同模型的两组依次执行。采样前先通过三端自测，核对所有固定端点和已有账单。任一平台出现故障时停止派发新会话。Windows 完整判题按批次保存，恢复时检查已完成的脚本和审计记录。
- 报告见 `report-zh.md` 和 `linux.csv`、`mac.csv`、`windows.csv`。每个平台和模型单独配对，只有两组都严格通过的题才进入配对成本。另列例外、仅列路径和实际执行的数据操作。Windows 的文件名边界用例使用合法的特殊字符，两组相同，和 Unix 不逐字节等同。
- 新实验的 macOS Zsh 在 Pi、公开检查、隐藏判题和审计中统一使用 `LANG=en_US.UTF-8`，不继承宿主的 `LC_ALL`。Windows 两组的题面都提示如何用 `$args` 接收带前导短横线的位置参数。历史结果按原计划保留。
- `audit_target_on_write` 统计独立审计中需要改动、确实发生改动、该步通过且对应操作成功的步骤数。分母为实际观察到的 `audit_write_steps`。未定义目标的任务留空。一次调用和一次文件变化同时出现，不能证明两者有因果关系。
- 新的原生分段实验在各模型的 `plan.json` 中用 `write_targets` 冻结所选题目的[目标操作](paired_evidence.py)。拼接和截取二进制分别对应 `raw join` 和 `raw slice`。旧计划缺少这个字段时沿用当时的清单。跨轮比较采用率时，先对齐有目标定义的题目。
- `prewrite_requests` 和 `prewrite_tokens` 仅统计最后一次尝试中首次 Pi `write` 调用之前的完整回复和含缓存 token，排除发出写入的当轮。写入可能针对测试文件。未调用 `write` 时留空。总费用始终包含所有尝试。
- 回执延迟或限流时，仅重试查询已有响应的 GET，累计退避最多 301 秒，网络请求耗时另计。无法核对时停止，保留记录。不会为获取回执重发推理请求。

## 在 macOS 和 Windows 内运行 Pi

复测 `reports`、`replace`、`csv_report` 时用 `native`。两平台分别生成脚本。每个平台 3 题 × 2 个模型 × 2 组，共 24 个会话，每会话 $0.20，合计标称 $4.80。这个目录有独立账本，不复用以前的提交，不重跑 Linux。

```sh
N=/absolute/path/to/new-native-run
bash "$B" native "$N" --source "$D" --windows-base "Windows 11 ARM test" --jobs 8
```

`$D` 指向上面的 Linux 试跑目录，提供已冻结的题序、模型、端点、Skill、Pi 和密钥路径。controls 下还要有已构建的 `afdata-mac`。Windows 会校验并复用原有补测的程序和参考结果，缺少时在新实验目录构建和校准。模板要求见下节。首次运行按固定 SHA-256 校验下载的 ARM64 Node，打包同一版 Pi。宿主保管密钥，客机只连接本机的推理转发进程。

| 操作 | 命令 |
|---|---|
| 首次只准备运行包和 Windows 临时模板 | 在首次命令末尾加 `--prepare` |
| 不付费，让 Pi 运行故意出错的脚本、检查报错并修复 | 在首次命令末尾加 `--smoke` |
| 只运行一个平台 | 在命令末尾加 `--platform mac` 或 `--platform windows` |
| 启动已准备的双平台测试，或继续双平台测试 | `bash "$B" native "$N" --jobs 8` |
| 只恢复已登记采样计划的平台 | `bash "$B" resume "$N" --jobs 8` |
| 查看各平台完成数和判题状态 | `bash "$B" status "$N"` |
| 停止派发，等待当前会话结算 | `bash "$B" pause "$N"` |
| 离线核对提交、调用、隐藏用例和回执，重建中文报告 | `bash "$B" report "$N"` |
| 不再续跑时移除本实验的 Windows 临时模板 | `bash "$B" native "$N" --cleanup` |

- macOS 使用 Tart 临时副本，Pi 的 `bash` 工具实际调用 `/bin/zsh`。每个并发会话有独立目录、Pi 历史和读写沙箱。提交 `solution.zsh`，用 `/bin/zsh -f` 判题。公开示例在同一虚拟机的独立目录运行，完整判题另起干净副本。
- Windows 用 UTM 临时副本运行 Pi 的 `powershell` 工具。仅在新建的无网络测试副本中预装运行包，保留该副本供恢复，正式判题后自动删除。每个会话从该副本创建一次性克隆，以 Local Service 运行。提交 `solution.ps1`，统一为带 BOM 的 UTF-8，用 Windows PowerShell 5.1 判题。公开检查和完整判题各用独立客机。
- Windows 两组共用相同的编码设置。启动器在解析第一条命令前把临时控制台切到 UTF-8。Pi 进程内的启动钩子使 PowerShell 继承该控制台，在原有初始化行设置原生命令的管道输入编码。离线自检验证中文语法错误、位置、退出码和直接传入 afdata 的中文。判题器在启动脚本前也设置控制台编码。
- 两边都允许 Pi 在提交前直接看到命令输出和错误，公开检查失败可继续同一会话。隐藏用例和判题结果不回传给模型。先用原脚本评分，再对工具组独立回放记录操作。执行审计不会将发现命令、帮助或失败调用算作采用。
- 按平台加锁，平台内的同题同模型两组依次执行，题目与模型之间并发。两个平台一起运行时分配 `--jobs` 的并发名额。UTM 创建和删除副本时串行更新虚拟机列表。停止或故障后重用原目录，已结算的会话不重采。详情见 `report-zh.md`、`mac.csv` 和 `windows.csv`，只跑一个平台时生成对应的 `mac-zh.md` 或 `windows-zh.md`。

### 单独验证工具组

用 `--probe MODEL TASK` 指定试跑中的模型和题目，显式选择一个平台，在新目录只启动一个必须使用组会话。下面的命令会发起付费请求，停止线为原计划的单会话金额。

```sh
P=/absolute/path/to/new-probe
bash "$B" native "$P" --source "$D" --windows-base "Windows 11 ARM test" --platform windows --probe openai/gpt-6-luna reports
```

单测保留原来的题面、CLI、模型和路由，用当前工作区的 Skill 快照和通用指令。公开检查、隐藏判题、执行审计和核账沿用完整流程。加 `--prepare` 只做准备。加 `--smoke` 使用模拟回复并独立回放所选题的参考脚本，结果保存为平台目录下的 `probe-control.json`，不计入模型成绩。再次执行原命令只恢复该会话。结果写入对应平台的中文报告和 CSV，不计算配对节省率。报告单独标出只列路径的脚本。成功调用本身不能证明脚本如何使用结果。

## 历史实验的 Bash 回放与 PowerShell 补测

沿用同一个实验目录 `$D`。默认取已核验的前三题，保存到 `$D/supplements/3/`，原有 Linux 判题和账本不变。

```sh
bash "$B" supplement "$D" --windows-base "Windows 11 ARM test" --jobs 8
```

这条命令包含 macOS 回放与 **付费 Windows 采样**。再次执行会跳过已有提交，恢复未完成的环节。首批 3 题 × 2 模型 × 2 组，每会话 $0.20，Windows 本轮标称 $2.40。单次在途回复仍可能越过停止线。启动前检查模板和运行条件，主机保管推理密钥，两个模型使用原计划的固定路由，Windows 独立核账。

| 操作 | 命令 |
|---|---|
| 只测 UTM 控制权限、Guest Agent 和 PowerShell，无推理 | `bash "$B" windows-check --base "Windows 11 ARM test"` |
| 编译 Windows 程序，验证 PowerShell 加载、中文管道、报错和参考判题，无推理 | `bash "$B" windows-check --base "Windows 11 ARM test" --prepare /absolute/path/to/scratch` |
| 只回放 macOS，无推理 | `bash "$B" supplement "$D"` |
| 在新副本跟踪每份失败脚本的首个失败用例，不改变得分 | `bash "$B" supplement "$D" --diagnose-mac` |
| 在独立 Windows 副本回放各会话最近一次公开检查未通过的草稿，无推理 | `bash "$B" windows-check --base "Windows 11 ARM test" --diagnose "$D"` |
| 在副本的公开用例对照本地草稿，可重复给出 `--script` | `bash "$B" windows-check --base "Windows 11 ARM test" --diagnose "$D" --task reports --script /absolute/path/to/draft.ps1` |
| 查看已结算和待核费用、结束数 | `bash "$B" status "$D"` |
| 暂停派发，等待已启动会话结算 | `bash "$B" pause "$D"` |
| 只从现有结果和回执重建主报告、补测报告 | `bash "$B" report "$D"` |

### 运行条件和可比范围

- macOS 使用带 Guest Agent 的 `afdata-macos` Tart 模板和 controls 中的 `afdata-mac`、`mac.jsonl`。与 Linux 对照校验程序指纹和参考结果。使用无网络临时副本回放同一批 Bash 脚本，不改写脚本。可选 `--tasks 3|11|41` 选择已有完整检查点，外部题不参与 macOS 回放。Linux 题面没要求 macOS 兼容，所得分数只衡量可移植性。
- Windows 使用 UTM 的 QEMU 模板，需已关机，安装 QEMU Guest Agent、Windows PowerShell 5.1、tar.exe，并能运行 x64 程序。模板必须专供测试，移除个人数据、凭据和外接介质。首次允许启动程序控制 UTM。脚本只启动临时克隆，禁用网卡、共享目录与串口，使用一次性磁盘。公开验收和隐藏判题使用不同克隆。客机只接收测试文件，不挂载宿主目录。来自同一批的脚本使用各自独立的临时目录，共用该批的 Windows 客机。
- 在 Mac 上预装 Rust 的 `x86_64-pc-windows-gnu` 目标和 `x86_64-w64-mingw32-gcc`。控制器用锁文件编译 Windows CLI 和执行审计程序，从 Python 官网取得 3.13.9 嵌入包并核对 SHA-256。Python 只用于判题。Linux 的编辑环境仍用同一份 Pi 运行包与 Apple container 运行时。
- Windows 目前校验了 `reports`、`replace`、`csv_report` 三题。Pi 在断网 Linux 编辑区生成 `solution.ps1`。两组都知道只有提交后才会在 Windows 运行，公开检查失败可在原会话修复。新实验的公开反馈在 PowerShell 报错定位到脚本时附行号，不回传原始输出。已有实验按各自冻结的反馈规则恢复。判题统一使用带 BOM 的 UTF-8 文件和 Windows PowerShell 5.1。纯 PowerShell 组可用内置命令和 .NET，必须使用组另有 Skill 与 PATH 上的 afdata.exe。公开检查对后一组记录实际操作，隐藏判题先按原文件评分，另做执行审计。帮助、版本查询和命令失败不计使用。Windows 脚本和 Bash 脚本分开比较。
- 并发按模型和题目的组合计。每个组合的两组依照预定顺序串行执行，公开判题在客机内排队，隐藏判题可并行。完整结果见 `report-zh.md`、`mac.csv`、`windows.csv`。原始脚本、诊断和回执留在私有目录。独立诊断只重放公开用例，不算作交付或得分。原草稿诊断保存为 `windows-diagnostics.json`，手工指定草稿的对照保存为 `windows-replay.json`。
