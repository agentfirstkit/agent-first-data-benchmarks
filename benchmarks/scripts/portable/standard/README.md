# Unix 与可选 afdata 的同题实验

[计划](study.json)固定 41 题的顺序。DeepSeek 与 Luna 分别比较 Unix 和自然提供 Skill 两组，逐题交换起始条件。无逐轮提醒。每个模型固定一个端点，关闭回退。每组 41 个独立会话，历史记录不进入新的配对。遵循[提交标准](../../standard-zh.md)。

每会话 $0.20，每模型 $16.40，整轮标称 $32.80。每次回复后结算，末次回复可能越线。先确定整轮授权范围和停止条件。准备与核验不需要推理密钥。

## 离线准备

在项目根目录操作。使用[环境准备说明](../agent-cost/README.md#prepare-without-a-model-call)中的 SDK、外部输入与终端题目录。D 为新建的私有实验目录，BIN 指向当前构建的 macOS 程序，路径均用绝对路径。

```sh
umask 077
B=benchmarks/scripts
PI="$B/pi"
C="$D/controls"
mkdir "$C"
cp "$BIN" "$C/afdata-mac"
cp -R skills/agent-first-data "$C/agent-first-data"
cp "$B/portable/standard/study.json" "$D/study.json"
bash "$B/linux.sh" --export-binary > "$C/afdata-linux"
python3 -I -B "$PI/robust_review.py" controls "$C/review" --with-keys
bash "$B/linux.sh" --reviewed "$C/review/review.json" > "$C/linux.jsonl"
python3 -I -B "$B/tart_vm.py" --afdata "$C/afdata-mac" --reviewed "$C/review/review.json" > "$C/mac.jsonl"
```

分别使用计划中的两个 MODEL，RUNS 对应各自的独立目录 `$D/deepseek/runs`、`$D/luna/runs`。控制器核验两端参考判题、题序、输入、程序、Skill、端点和 SDK。prepare 通过模拟供应商自检，目标目录必须不存在。

```bash
args=(--model "$MODEL" --out "$RUNS" --sdk "$SDK" --inputs "$INPUTS" --root "$TERMINAL"
      --linux "$C/afdata-linux" --mac "$C/afdata-mac" --skill "$C/agent-first-data")
bash "$PI/run.sh" --robust prepare "${args[@]}" --study "$D/study.json" --controls "$C/linux.jsonl" "$C/mac.jsonl"
bash "$PI/run.sh" --robust verify "${args[@]}"
```

确认两个模型各有 82 个待跑会话。

```sh
python3 -I -B "$PI/robust_progress.py" --runs "$D/deepseek/runs" "$D/luna/runs" --out "$D/progress.csv"
```

## 获得授权后采样

每个模型先跑会话 1–6，核对实际费用、缓存、端点及异常中断。扩样沿用原计划和已完成会话，按 7–22、23–82 继续。每模型保持串行。仅在核实基础设施中断和历史费用后使用 `--resume`。首批有截断、上游变化或账目异常时先查原因。保留失败，禁止因结果不佳重跑。

```bash
bash "$PI/run.sh" --robust sample "${args[@]}" --key-file "$KEY_FILE" --first "$FIRST" --last "$LAST"
```

按[分批判题和快照步骤](../agent-cost/README.md#grade-and-retain-each-checkpoint)操作，GROUP 指向 D，BIN 使用已冻结的 macOS 程序，外部题显式传入已冻结的 Linux 程序。候选脚本只在一次性客机中执行。使用两个模型的全部已判记录生成独立的 `results-3`、`results-11`、`results-41`。每次运行 `robust_costs.py --check` 离线复核快照。

## 看结果

以快照内的 `standard-zh.md` 为主。严格通过使用 `extended`，保存稿使用 `saved_extended`，两者都含适用的等价键测试。正式交付、触限、损坏和用途审计分列。计入各费用档的条件为提交时累计费用不超过门槛且严格通过。只用共同通过题比较效率。缺失、未匹配和进行中的会话保留在 `progress.csv`，单列其费用和原因。结论需结合脚本与失败证据复核。

每会话统计 Linux 端 Bash 可见的完整 JSON 帮助行及字节。导航指有子命令但无用法的入口。交互计数从本会话首次读、写、编辑或 Bash 请求开始，到首个带字符串 code 的非帮助 JSON 结果之前为止。输出缺失时留空，不能据此断言没有使用工具。自然采用以两端实际执行审计为准。
