# 新版 afdata 对交付有什么影响？

[冻结题序与模型](study.json) · [实验入口](../../pi/paired_builds.py) · [沿用的判题与计费规则](../agent-cost/protocol-zh.md)

本文保留两个版本的原始对照方案。新提交的效果对比请按[基准提交标准](../../standard-zh.md)另建计划。

本轮用 DeepSeek V4.1 Flash 1214 和 GPT-6 Luna。每款模型都对同一批 41 题独立采样。旧版使用[原实验的程序与 Skill 指纹](../luna/plan.json)，新版使用独立校验过的程序与配套 Skill。两版的 CLI 帮助分别为 v3 和 v4。**主要问题是自然提供 Skill 时，新版相对旧版新增通过、失去通过各多少题。** 同时改了命令能力和 Skill，不能将差值单独归因于帮助长度。

## 设计与停止线

| 两版各做一次 | 模型可见内容 | 解释范围 |
| --- | --- | --- |
| 纯 Unix | 只有基准工具 | 两次独立重复，用于观察采样波动 |
| 自然提供 Skill | 加入 afdata 和可读的 Skill，模型自行决定是否用 | 主要对照，保留所有分配到的任务 |
| 逐轮提醒 | 每次请求追加同一段建议，仍可用 Unix | 辅助对照，检验提醒能否促进使用 |

不复用旧会话。按题交替先测旧版或新版，两款模型的起始顺序相反。每个版本内轮换三个条件的顺序。题面、公开样例、Pi 版本、推理策略、请求上限和超时不变。第一个请求起就限定唯一上游，DeepSeek 走 DeepSeek，Luna 走 OpenAI，禁用回退。供应商不可用则保留缺口。

| 累计进度 | 会话数 | 标称美元 | 用途 |
| --- | ---: | ---: | --- |
| 前 3 题 | 36 | 0.72 | 核对路由、回执和两端回放 |
| 前 11 题 | 132 | 2.64 | 复核上次初报覆盖的题目 |
| 全部 41 题 | 492 | 9.84 | 同模型、同题的完整配对 |

每个会话的停止线为 0.02 美元，每款模型每个版本累计 2.46 美元。每次回复后结算，跨线的回复全额计费，**标称金额不是账单上限**。每个分配只有一个样本，聚焦两款已知模型及部分参与过开发的题，不能推断所有开源或闭源模型的表现。阶段检查仅核对流程和费用，不根据谁领先更换题目、放宽验收或重跑失败项。

## 如何判读

- 37 道跨平台题要求同一脚本在 Linux 和 macOS 都通过，含适用的等价键、布局、根路径和诊断输入。4 道外部题要求 Linux 原始及变体回放都通过。严格通过还要求在预算内正式交付。无额度、超支及未提交计失败，技术中断或未判题保留为缺口。
- 各模型单独报告同题新增和失去的通过数，列出两次纯 Unix 的波动。对照各版本内自然提供与提醒、自然提供与纯 Unix 的差异。不得按是否采用工具筛选主表。
- 分别记 Pi 成功读取 Skill、Bash 回执出现完整 JSON 帮助、脚本通过两端执行审计的会话数。帮助按完整事件统计条数与 UTF-8 字节（不含换行），不覆盖纯文本、被裁切或重定向的输出，也不能证明模型认真阅读。外部题和无脚本会话缺少使用审计，单列可审计分母。
- 输入 token 含缓存，取回执总量减输出量。实际费用包含失败和中断。两版的同一条件均达到 37/41 后才讨论同等可靠性下的费用。用 `pairs.csv` 中双方同时通过的题比较均价。所有任务的总费用仅反映开销。

## 离线准备

在项目根目录操作。使用绝对路径，`D` 为只供本次实验使用的私有目录。沿用[环境准备](../agent-cost/README.md#prepare-without-a-model-call)中的 SDK 和外部输入。下文 `OLD` 指向原实验的项目根，`OLD_LINUX` 与 `OLD_MAC` 是原实验留存的两份程序。`BIN` 指向新版 macOS 程序。先用相同参考脚本重新校验新版，保留两个平台的原始记录。

```sh
B=benchmarks/scripts
PI="$B/pi"
C="$D/controls"
mkdir -m 700 "$C"
bash "$B/linux.sh" --export-binary > "$C/afdata-linux"
python3 -I -B "$PI/robust_review.py" controls "$C/review" --with-keys
bash "$B/linux.sh" --reviewed "$C/review/review.json" > "$C/linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$BIN" --reviewed "$C/review/review.json" > "$C/mac.jsonl"
python3 -I -B "$PI/paired_builds.py" prepare --directory "$D/paired" \
  --baseline-skill "$OLD/skills/agent-first-data" --baseline-linux "$OLD_LINUX" --baseline-mac "$OLD_MAC" \
  --candidate-linux "$C/afdata-linux" --candidate-mac "$BIN" --controls "$C/linux.jsonl" "$C/mac.jsonl" \
  --sdk "$SDK" --inputs "$INPUTS" --root "$TERMINAL"
python3 -I -B "$PI/paired_builds.py" verify --directory "$D/paired"
```

`prepare` 用模拟供应商核对 12 种组合，冻结四份计划与采样顺序，拒绝覆盖旧目录。`verify` 核对两个版本的程序、Skill、样例、SDK、上游和校验记录，不需要密钥。`paths.json` 含本机路径，仅供本地使用。

## 付费采样与判题

只有 `sample` 发起推理。按模型分别执行，`MODEL` 使用计划中的精确 ID，`KEY_FILE` 是实验目录外仅本人可读的推理密钥文件。每款模型串行执行。前 3 题后按 4–11、12–41 继续。参数接收题号，控制器负责换算会话编号。只在确认供应商中断并核实回执后用 `--resume` 恢复，历史支出继续计入。

```sh
python3 -I -B "$PI/paired_builds.py" sample --directory "$D/paired" \
  --model "$MODEL" --first-task 1 --last-task 3 --key-file "$KEY_FILE"
```

对 `$D/paired/baseline` 和 `$D/paired/candidate` **分别**按[判题与导出步骤](../agent-cost/README.md#grade-and-retain-each-checkpoint)操作。每个目录下 `model-1/runs` 是 DeepSeek，`model-2/runs` 是 Luna。三次判题的新增会话范围分别为 1–9、10–33、34–123。两版均使用本次控制器打包与汇总，旧版的 Linux 回放调用 `$OLD/benchmarks/scripts/linux.sh`，新版使用当前的脚本。外部题与 macOS 回放分别传对应版本的程序。候选脚本仅在一次性隔离环境里执行。

两版各自保留 `results-3`、`results-11`、`results-41` 快照，完整时各含 246 个会话。离线比较要求两版均为同一段完整题序、同一模型集及同一套任务输入，拒绝错配和复用同一版本。

```sh
python3 -I -B "$PI/paired_builds.py" compare --baseline "$D/paired/baseline/results-3" \
  --candidate "$D/paired/candidate/results-3" --directory "$D/comparison-3"
```

输出 `report-zh.md`、`summary.csv` 和 `pairs.csv`。各版本快照另存逐会话记录和相对纯 Unix 的对照表。原始会话、密钥、账单回执及生成脚本保留在私有目录。
