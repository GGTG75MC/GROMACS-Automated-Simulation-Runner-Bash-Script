# GROMACS Automated Simulation Runner（GROMACS 自动化模拟运行器）

<p align="center">
  <img src="assets/GROMACS_Automated_Simulation_Banner.png" width="100%" alt="GROMACS_Automated_Simulation_Banner.png">
</p>

<p align="center">
  <b>语言：</b> <a href="README.md">English</a> · <a href="README.es.md">Español</a> · <b>中文</b>
</p>

## 概述

这是一个 Bash 脚本，用于自动运行一组（队列）GROMACS 分子动力学模拟。每个模拟的执行顺序、工作目录和输入坐标**完全由 `.mdp` 文件名**决定。运行过程中，它会显示 `mdrun` 当前步数的**实时进度条**、**预计完成时间（ETA）**、当前处于**队列中的哪个位置**，并在每个模拟结束后报告**整个队列的状态**。

> 脚本界面默认是西班牙语，目前提供**西班牙语和英语**两种界面（暂无中文界面）。运行时加上 **`--lang en`**（或设置 `GMX_RUNNER_LANG=en`），所有提示信息、日志和 `--help` 都会显示为英文。语言参数也可以用中文书写，例如 `--语言 英语`。详见[界面语言](#界面语言--lang)。本文档中的输出示例均为英文界面。

## 主要功能

- **西班牙语或英语界面**：使用 `--lang es|en` 切换；参数名和参数值可以用英语、西班牙语或中文书写（`--language english`、`--idioma inglés`、`--语言 英语`）
- **实时进度条**：显示 `mdrun` 的步数（`当前步 / nsteps`）、百分比以及在队列中的位置（`Sim 2/6`）
- **预计完成时间（ETA）**：根据实测的 `mdrun` 速度计算当前模拟的结束时间（`ETA Wed 02 Dec · 14:30:12`）
- **队列状态**：每个模拟开始和结束时显示（`Queue: 2/6 processed (33%)`），并统计成功与失败数量
- **自动识别** `Base/` 中的拓扑文件和坐标文件
- **GROMACS 检测与选择**：在 `PATH` 中查找所有 `gmx*` 可执行文件（`gmx`、`gmx_mpi`、`gmx-2025` 等），若有多个则**询问使用哪一个**，并显示版本、MPI 类型、GPU 和精度
- **命令行传递 `mdrun` 参数**：`./run.sh -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v` 会把这些参数传给队列中每一个模拟的 `mdrun`
- **提前校验参数**：在启动任何计算之前，用你安装的 GROMACS 版本检查参数，并拒绝会破坏队列的参数（`-maxh`、`-nsteps`、`-noappend` 等）
- **按 `.mdp` 文件编号决定执行顺序**
- **安全续算**中断的模拟（`.cpt` 检查点）：若续算失败，**不会**从头重跑，也不会覆盖 `.tpr`
- **按能量项名称提取能量**（而不是固定序号），适用于任何力场和系综
- **能量保护**：如果 `mdrun` 已完成但缺少 `.xvg` 文件，只重新提取能量
- **不使用 `eval`**：GROMACS 命令（以及 `--launcher`）以 **Bash 数组**构建；含空格或特殊字符的名称作为字面参数传递，绝不会被当作代码执行
- **严格的 `grompp`**：默认不使用 `-maxwarn`，任何 `WARNING` 都会停止该阶段，并显示诊断信息、写入日志。若要接受警告，必须使用 `--maxwarn N --maxwarn-reason "..."`，原因会被记录
- **每个模拟的真实状态**（`COMPLETED` / `INTERRUPTED` / `FAILED`）：依据 `.tpr`、`mdrun` 的 `.log`（是否到达最后一步）以及与 `.mdp` 的一致性判断，而不仅仅看文件是否存在
- **阶段间的连续性**：从上一个动力学阶段创建新阶段时，在适当情况下 `grompp` 会接收 `-t <上一阶段>.cpt`
- **阶段间依赖**：某个阶段失败时，只阻塞依赖它的阶段（使用 `--stop-on-error` 时则停止整个队列）
- 出错时返回非零的**全局退出码**（见[退出码](#退出码)）
- **独立的后处理**：`gmx energy` 失败不会被误认为 `mdrun` 失败，也不会强制重跑已完成的动力学
- **明确选择 `Base/` 文件**：要求只有一个 `.top` 和一个 `.gro`，或者用 `--top` / `--gro` 指定
- **延长模式**（`--extend`）：使用 `gmx convert-tpr -extend` 延长已完成的模拟
- **真实的警告计数**：最终汇总会统计每一条记录的 `WARNING`
- **完整日志**：带横幅以及带时间戳的日志文件
- **进度条自适应**控制台宽度，即使运行中调整窗口大小也能正确显示
- **非交互模式**：当输出被重定向（cron、`nohup`、`> 文件`）时关闭进度条；队列状态仍会输出到控制台和日志

## 所需的文件结构

```
project/
├── Base/
│   ├── system.top           # 拓扑文件
│   └── system.gro           # 初始坐标文件
├── MDPs/                    # 模拟参数文件
│   ├── 01-150-Base-MIN.mdp
│   ├── 02-150-MIN-ANE.mdp
│   ├── 03-150-ANE-NPT.mdp
│   ├── 04-150-NPT-NVT.mdp
│   ├── 05-160-150_NVT-NVT.mdp
│   └── ...
└── run.sh                   # 主脚本
```

## MDP 文件命名规则

格式：`编号-目录-参考-模拟名.mdp`

| 字段 | 含义 | 示例 |
|---|---|---|
| `编号` | 执行顺序 | `01`、`02`、`03`…… |
| `目录` | 运行模拟的目录 | `150`、`160` |
| `参考` | 输入坐标的来源（`Base` 或之前的某个模拟） | `Base`、`MIN`、`150_NVT` |
| `模拟名` | 模拟的名称/类型 | `MIN`、`ANE`、`NPT`、`NVT` |

### 示例

- `01-150-Base-MIN.mdp` → 第一个模拟，目录 `150`，从 `Base` 的坐标开始，类型 `MIN`
- `05-160-150_NVT-NVT.mdp` → 第五个模拟，目录 `160`，从 `150/NVT/NVT.gro` 开始，类型 `NVT`

### 解析规则

- 文件名按 `-` 分割：第一个字段为编号，第二个为目录，最后一个为模拟名，中间剩余部分为参考。
- 在参考字段中，下划线 `_` 会转换为 `/`（因此 `150_NVT` 指向 `150/NVT`）。
- 模拟名（最后一个字段）决定提取哪些能量。允许带后缀，例如 `NPT.Berendsen` 或 `NPT.Parrinello`，按 `NPT` 处理。
- 由于 `-` 是分隔符，**任何字段内都不能使用 `-`**。

## 生成的目录结构

```
project/
├── 150/
│   ├── MIN/
│   │   ├── MIN.tpr, MIN.gro, MIN.edr
│   │   ├── potential.xvg
│   │   └── ...
│   ├── ANE/
│   │   ├── ANE.tpr, ANE.gro, ANE.edr
│   │   ├── temp-press.xvg
│   │   └── ...
│   ├── NPT/
│   │   ├── NPT.tpr, NPT.gro, NPT.edr
│   │   ├── temp-press.xvg
│   │   ├── Volumen.xvg
│   │   └── ...
│   └── NVT/
│       └── ...
├── 160/
│   └── NVT/
│       └── ...
└── simulation_log_YYYY.MM.DD_HH.MM.SS.log
```

## 进度与队列状态

共有三个元素，约定相同：**队列百分比只统计已经结束的模拟**（无论成功还是失败），不包括正在运行的那个。以下示例使用 `--lang en`。

### 1. 开始行（仅终端）

在每个模拟的开始横幅下方打印：

```
Sim 2/6 running · 1/6 processed (16%)
```

### 2. `mdrun` 步数进度条（仅终端）

每秒在同一行刷新，包含队列位置和 ETA：

```
██████████████░░░░░░░░░░░░░░░░  46%  Step 4600/10000 · Sim 2/6 · ETA Wed 02 Dec · 14:30:12
```

完成时：

```
██████████████████████████████ 100%  ✓ Step 10000/10000 · Sim 2/6
```

能量最小化（`steep`、`cg`、`l-bfgs`）可能在达到 `nsteps` 之前就收敛：

```
██████████████████████████████ 100%  ✓ Finished at step 312 (max. 5000) · Sim 1/6
```

如果 `.mdp` 没有定义 `nsteps`，只显示步数计数，不显示进度条。

### 3. 每个模拟结束后的队列状态（控制台和日志）

**每一个**模拟（无论是运行、因已完成而跳过、续算还是失败）之后都会记录：

```
[2026-01-15 11:02:40] [PROGRESS] Queue: 2/6 processed (33%) · ✓ 2  ✗ 0
...
[2026-01-15 14:30:05] [PROGRESS] Queue: 6/6 processed (100%) · ✓ 6  ✗ 0 · queue finished
```

`✓` 统计成功的模拟，`✗` 统计失败的模拟，因此带错误的 `6/6` 不会被误认为全部成功。如果只有 `gmx energy` 失败，会追加 `⚠ N (gmx energy only)`；如果有阶段因依赖而被阻塞，会追加 `⊘ N blocked`。

### 当前步数的计算方式

1. 从 `.mdp` 读取 `nsteps` 和 `integrator`（忽略注释、大小写以及键名中 `-` 与 `_` 的区别）。
2. `gmx mdrun -v` 在**后台**运行，其输出写入日志文件。
3. 每秒结合两个来源确定当前步数，取较大者：
   - 脚本日志中 `mdrun` 的 `-v` 输出（格式包括 `step N, will finish...`、带区域分解前缀的行，以及最小化中的 `Step= N, Dmax=`）；
   - GROMACS 自身 `.log` 中的 `Step Time` 表（每 `nstlog` 步更新一次）。
4. 进度条按可用宽度重绘。若调整窗口大小（`SIGWINCH`），会立即清除并重绘。

### 预计完成时间（ETA）

步数旁边显示当前模拟大约的完成时间：

```
████████████░░░░░░░░  60%  Step 30000/50000 · Sim 2/6 · ETA Wed 02 Dec · 14:30:12
```

（西班牙语界面：`ETA Mié 02/12 · 14:30:12`。）

- 根据**实测**的 `mdrun` 速度计算：`剩余步数 × (已用时间 / 已完成步数)`，以第一次观测到的步数为基准。因此不会把 `mdrun` 的启动时间、以及从 `.cpt` 续算前已完成的步数计算在内。
- 最初几秒（或步数尚未前进时）显示 `ETA calculating…`。
- 如果模拟在另一天结束，会追加 `(+Nd)`，例如 `ETA Sat 05 Dec · 03:10:44 (+3d)`。
- 能量最小化（`steep`、`cg`、`l-bfgs`）不显示 ETA，因为它们可能远早于 `nsteps` 收敛；未定义 `nsteps` 时也不显示。

## GROMACS 的选择

启动时，脚本遍历 `PATH` 查找 `gmx*` 可执行文件，并通过运行 `--version` 确认它们**确实是 GROMACS**（名称相似的无关文件会被排除）。指向同一二进制文件的链接（例如 `/bin` → `/usr/bin`）只计一次。

| 情况 | 行为 |
|---|---|
| 指定了 `--gmx <名称\|路径>` 或 `GMX_BIN` 变量 | 使用该可执行文件（优先于自动搜索） |
| 找到**一个** | 直接使用 |
| 找到**多个**且有终端 | 显示菜单供选择 |
| 找到**多个**但没有终端（`nohup`、`cron`） | 报错：无法询问，必须指定 `--gmx` |
| 一个都没找到 | 报错并给出说明（加载 `GMXRC` 或使用 `--gmx`） |

```
Which GROMACS do you want to use? (2 found)

  (1) gmx_mpi
      2025.1 · MPI: MPI · GPU: CUDA · mixed
      /usr/local/gromacs-2025/bin/gmx_mpi
  (2) gmx
      2024.3 · MPI: thread_mpi · GPU: CUDA · mixed
      /usr/local/gromacs-2024/bin/gmx

Select [1-2]:
```

所选的可执行文件会用于脚本中的**所有**命令（`grompp`、`mdrun` 和 `energy`），并连同版本信息记录在日志中。

> 如果有两个同名安装（两个目录下都有 `gmx`），菜单会分别列出并显示路径。若不想通过菜单选择，可传入完整路径：`--gmx /opt/gromacs-2025/bin/gmx`。

### MPI 版本

- **thread-MPI** 版本（常见的 `gmx`）使用 `-ntmpi` / `-nt` 分配 rank。
- **真正的 MPI** 版本（`gmx_mpi`）不接受 `-ntmpi` 或 `-nt`；rank 数在用 `mpirun` 启动时设定。这就是 `--launcher` 的用途：

```bash
./run.sh --gmx gmx_mpi --launcher "mpirun -np 4" -ntomp 2
```

如果选择了真正的 MPI 版本但没有 `--launcher`，`mdrun` 将以 1 个 rank 运行（脚本会给出提示）。如果对真正的 MPI 版本传入 `-ntmpi` 或 `-nt`，脚本同样会提示。

`--launcher` 按**空格拆分为参数数组**（不解析引号和 shell 特殊字符）。如果需要带空格的参数或更复杂的逻辑，请编写一个小的包装脚本并将其作为 launcher 传入。

## `mdrun` 参数

启动脚本时写的所有**不属于**脚本自身选项的内容，都会原样传给 `gmx mdrun`，应用于队列中的**每一个**模拟（包括从检查点续算）：

```bash
./run.sh -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v -stepout 250000
```

对每个模拟相当于：

```bash
gmx mdrun -s <SIM>.tpr -deffnm <SIM> -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v -stepout 250000 > log
```

其中 `-s`、`-deffnm`、日志和路径都由脚本处理。

### 规则

- **默认值**：不加参数时，脚本使用 `-v -pin auto`。如果你传入 `-v`/`-nov` 或 `-pin ...`，则使用你的值替换脚本的默认值（不会重复）。`-pin` 需要**完整的值**（`auto`、`on` 或 `off`）：像 `-pin o` 这样的缩写有歧义，脚本会在开始前拒绝。
- **字面参数**：你的参数保存在数组中，原样传给 `mdrun`，不会被重新解释为 shell 代码（例如 `-cpt '5; touch x'` 是一个参数）。
- **脚本选项**使用双横线（`--gmx`、`--launcher`、`--allow-risky`、`--lang`、`--help`）；**`mdrun` 参数使用单横线**。可以用 `--` 明确分隔：`./run.sh --gmx gmx -- -ntomp 8`。
- **用 GROMACS 自身校验**：在第一个模拟之前，脚本会在临时目录中运行 `mdrun <你的参数> -s <不存在的文件>`。GROMACS 的解析器会在查找 `.tpr` 之前拒绝未知参数或无效值，因此拼写错误能在几秒内被发现，而不是等到队列运行到第 3 阶段。由于使用的是你真实的 GROMACS，它会遵循不同版本间变化的参数以及隐藏参数。
- **相对路径**：`mdrun` 在 `<目录>/<SIM>/` 中运行，因此参数中的相对路径（例如 `-table`）会相对于该目录解析。请使用绝对路径。
- **参数是全局的**：同样作用于最小化、退火、NPT 和 NVT。没有按阶段区分的参数。

### 脚本不允许的参数

| 参数 | 状态 | 原因 |
|---|---|---|
| `-s`、`-deffnm`、`-cpi`、`-cpo`、`-o`、`-x`、`-c`、`-e`、`-g` | 始终拒绝 | 脚本自己管理每个模拟的文件和续算（`-cpi` 仅在续算时自动添加） |
| `-maxh` | 拒绝（除非 `--allow-risky`） | `mdrun` 会提前结束并返回 0：脚本会认为已完成，下一阶段将使用未完成的 `.gro` |
| `-nsteps` | 拒绝（除非 `--allow-risky`） | 覆盖 `.mdp` 中的 `nsteps`；进度条和完成度检查将不再可靠 |
| `-noappend` | 拒绝（除非 `--allow-risky`） | 输出被拆分为 `.partNNNN` 文件，破坏续算和完成检测 |
| `-rerun` | 拒绝（除非 `--allow-risky`） | 不运行动力学，只重新计算轨迹的能量 |
| `-multidir`、`-replex`、`-nex`、`-reseed` | 拒绝（除非 `--allow-risky`） | 多重模拟 / 副本交换：队列流程不支持 |
| `-nov` | 允许，但给出提示 | 没有 `-v` 时，进度条只能依据 GROMACS 的 `.log` 更新（每 `nstlog` 步） |

### `mdrun` 参数参考

列表基于 GROMACS 2023 的 `gmx mdrun -h`，并对照了近期版本（2024-2026）的文档。**可用参数取决于版本**；你的版本的确切列表可用 `gmx mdrun -h` 查看，脚本在校验时会自动使用。

图例：✓ 可以传入 · ⛔ 由脚本管理 · ⚠ 仅在 `--allow-risky` 下可用。

#### 线程、rank 与亲和性

| 参数 | 取值（默认） | 说明 | |
|---|---|---|---|
| `-nt` | int（0 = 自动） | 启动的线程总数 | ✓ |
| `-ntmpi` | int（0） | thread-MPI rank 数（仅 thread-MPI 版本） | ✓ |
| `-ntomp` | int（0） | 每个 rank 的 OpenMP 线程数 | ✓ |
| `-ntomp_pme` | int（0 = 与 `-ntomp` 相同） | 每个 PME rank 的 OpenMP 线程数 | ✓ |
| `-npme` | int（-1 = 自动） | 专用于 PME 的 rank 数 | ✓ |
| `-pin` | `auto` / `on` / `off` | 将线程绑定到核心（亲和性） | ✓ |
| `-pinoffset` | int（0） | 第一个线程绑定的起始逻辑核心 | ✓ |
| `-pinstride` | int（0 = 尽量减少每个物理核心上的线程） | 绑定线程之间的间隔 | ✓ |

> 如果在同一台机器上同时运行多个模拟，请使用 `-pin off` 或用 `-pinoffset` 错开，避免争用相同的核心。

> 脚本默认使用 `-pin auto`（由 GROMACS 决定是否绑定）。如需显式绑定，传入 `-pin on`；脚本评审中提到，在 RTX 4090 Laptop 上运行 CB15 时已测试过 `-pin on` 搭配 `-ntmpi 1 -ntomp 8`。

#### CPU / GPU 计算分配

| 参数 | 取值（默认） | 说明 | |
|---|---|---|---|
| `-nb` | `auto` / `cpu` / `gpu` | 非键相互作用 | ✓ |
| `-pme` | `auto` / `cpu` / `gpu` | PME 计算 | ✓ |
| `-pmefft` | `auto` / `cpu` / `gpu` | PME 的 FFT | ✓ |
| `-bonded` | `auto` / `cpu` / `gpu` | 键合相互作用 | ✓ |
| `-update` | `auto` / `cpu` / `gpu` | 积分与约束 | ✓ |
| `-nbfe` | `auto` / `cpu` / `gpu` | 扰动的非键相互作用（自由能）。仅近期版本 | ✓ |
| `-gpu_id` | string | 可使用的 GPU ID（例如 `01`） | ✓ |
| `-gputasks` | string | 将每个任务（PP 和 PME）显式分配给某个 GPU | ✓ |

> 由于参数作用于**所有**阶段，请谨慎使用 `-update gpu`：最小化器（`steep`、`cg`、`l-bfgs`）不支持它，会导致队列中的最小化阶段失败。整个队列通常使用 `-nb gpu` 和 `-pme gpu`。

#### 区域分解与负载均衡

| 参数 | 取值（默认） | 说明 | |
|---|---|---|---|
| `-dd` | 3 个整数（`0 0 0` = 自动优化） | 区域分解网格，例如 `-dd 2 2 1` | ✓ |
| `-ddorder` | `interleave` / `pp_pme` / `cartesian` | DD 中 rank 的顺序 | ✓ |
| `-[no]ddcheck` | （是） | 在 DD 下检查所有键合相互作用 | ✓ |
| `-rdd` | real（0） | DD 下键合相互作用的最大距离（nm） | ✓ |
| `-rcon` | real（0） | P-LINCS 最大距离（nm） | ✓ |
| `-dlb` | `auto` / `no` / `yes` | 动态负载均衡 | ✓ |
| `-dds` | real（0.8） | 负载均衡时 DD 单元的初始余量 | ✓ |

#### 性能与可重复性

| 参数 | 取值（默认） | 说明 | |
|---|---|---|---|
| `-nstlist` | int（0 = 自动） | 使用 Verlet 缓冲时设置 `nstlist` | ✓ |
| `-[no]tunepme` | （是） | 优化 PP/PME 或 GPU/CPU 之间的 PME 负载 | ✓ |
| `-[no]reprod` | （否） | 避免影响二进制可重复性的优化 | ✓ |

#### 屏幕输出、检查点与控制

| 参数 | 取值（默认） | 说明 | |
|---|---|---|---|
| `-[no]v` | （否） | 逐步显示进度。脚本默认启用（进度条依赖它） | ✓ |
| `-pforce` | real（-1） | 打印大于该值的力（kJ/mol·nm） | ✓ |
| `-cpt` | real（15） | 检查点间隔（分钟） | ✓ |
| `-[no]cpnum` | （否） | 保留并编号检查点 | ✓ |
| `-xvg` | `xmgrace` / `xmgr` / `none` | `.xvg` 文件格式 | ✓ |
| `-[no]append` | （是） | 从检查点续算时追加到已有文件 | ✓ |
| `-nsteps` | int（-2 = 使用 `.mdp` 中的值） | 步数（覆盖 `.mdp`） | ⚠ |
| `-maxh` | real（-1） | 在 0.99 × 该时间（小时）后结束 | ⚠ |
| `-replex`、`-nex`、`-reseed` | int | 副本交换 | ⚠ |

#### 可选输入文件

| 参数 | 说明 | |
|---|---|---|
| `-s` | `.tpr` 文件 | ⛔ |
| `-cpi` | 输入检查点（续算时由脚本添加） | ⛔ |
| `-table`、`-tablep`、`-tableb` | 势能表（非键、成对和键合） | ✓ |
| `-ei` | Essential dynamics（`.edi`） | ✓ |
| `-awh` | AWH 初始参数 | ✓ |
| `-plumed` | PLUMED 文件（仅带 PLUMED 的版本） | ✓ |
| `-membed`、`-mp`、`-mn` | 将蛋白插入膜中 | ✓ |
| `-rerun` | 要重新处理的轨迹 | ⚠ |
| `-multidir` | 多重模拟目录 | ⚠ |

#### 输出文件

| 参数 | 说明 | |
|---|---|---|
| `-o`、`-x`、`-c`、`-e`、`-g`、`-cpo` | `.trr`、`.xtc` 轨迹，最终结构，能量，日志和检查点 | ⛔ |
| `-deffnm` | 所有文件的基础名 | ⛔ |
| `-dhdl`、`-field`、`-tpi`、`-tpid`、`-eo`、`-px`、`-pf`、`-ro`、`-ra`、`-rs`、`-rt`、`-mtx`、`-if`、`-swap` | 专用输出（自由能、电场、拉伸、旋转、Hessian、IMD、离子交换） | ✓ |

#### 隐藏参数（虽然 `-h` 中不显示，但可以使用）

可通过 `gmx -hidden mdrun -h` 查看。最有用的几个：

| 参数 | 说明 | |
|---|---|---|
| `-stepout` | `-v` 每隔多少步打印一次预计剩余时间（默认 100） | ✓ |
| `-resetstep`、`-[no]resethway` | 重置性能计数器（适合基准测试） | ✓ |
| `-ddcsx`、`-ddcsy`、`-ddcsz` | 各维度上 DD 单元的位置 | ✓ |
| `-imdport`、`-[no]imdwait`、`-[no]imdterm`、`-[no]imdpull` | 交互式分子动力学（IMD） | ✓ |

> 在 GROMACS 2023 中 `-stepout` 是隐藏参数但可以使用。如果以后的版本移除了它，脚本的校验会在开始前将其报告为未知参数。

### 示例

```bash
# 单个 GROMACS 版本，全部使用 GPU，8 个 OpenMP 线程
./run.sh --lang en -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v

# 不经菜单直接选择可执行文件
./run.sh --lang en --gmx gmx_mpi --launcher "mpirun -np 4" -ntomp 2

# 两块 GPU：一个 PP rank 在 GPU 0，一个 PME rank 在 GPU 1
./run.sh --lang en -ntmpi 2 -ntomp 4 -nb gpu -pme gpu -npme 1 -gputasks 01

# 无人值守运行（安装了多个 GROMACS 时必须指定 --gmx）
nohup ./run.sh --lang en --gmx gmx -ntmpi 1 -ntomp 8 -nb gpu -pme gpu > output.txt 2>&1 &

# 更频繁的检查点（每 5 分钟）且不绑定核心（同一节点上运行多个模拟）
./run.sh --lang en -cpt 5 -pin off
```

### 脚本自身的选项

| 选项 | 说明 |
|---|---|
| `--gmx <名称\|路径>` | 使用的 GROMACS 可执行文件（也可用 `GMX_BIN` 变量） |
| `--launcher "<命令>"` | 启动 `mdrun` 的前缀（例如 `"mpirun -np 4"`） |
| `--top <文件>` | 使用的拓扑文件（默认：`Base/` 中唯一的 `.top`） |
| `--gro <文件>` | 初始坐标（默认：`Base/` 中唯一的 `.gro`） |
| `--maxwarn <N>` | 允许最多 N 个 `grompp` 警告。必须配合 `--maxwarn-reason` |
| `--maxwarn-reason "<文本>"` | 使用 `--maxwarn` 时必填的原因；会写入日志 |
| `--stop-on-error` | 第一次失败时停止整个队列 |
| `--extend <目录/SIM>` | 延长已完成模拟的模式（需要 `--extend-ps`） |
| `--extend-ps <ps>` | 延长模式中追加的皮秒数 |
| `--allow-risky` | 允许标记为 ⚠ 的参数（不推荐） |
| `--lang <es\|en>` | 界面和日志的语言（默认 `es`）。别名：`--language`、`--idioma`、`--lenguaje`、`--语言` |
| `-h`、`--help` | 显示帮助（也可用 `--ayuda`、`--帮助`） |
| `--` | 脚本选项结束 |

## 界面语言（`--lang`）

脚本的所有信息（控制台、进度条、横幅、日志和 `--help`）都提供**西班牙语**和**英语**两种版本，默认使用西班牙语。**目前没有中文界面**；选择中文时会自动使用英语并给出提示。

```bash
./run.sh --lang en                 # 英语
./run.sh --语言 英语                # 同上，用中文书写
./run.sh --语言=英文                # 同上
./run.sh --language english        # 同上，用英语书写
./run.sh --idioma inglés           # 同上，用西班牙语书写
GMX_RUNNER_LANG=en ./run.sh        # 通过环境变量
```

| 项目 | 可接受的写法 |
|---|---|
| 参数名 | `--lang`、`--language`、`--idioma`、`--lenguaje`、`--语言`、`--語言`（也可用 `=`：`--lang=en`） |
| 英语 | `en`、`en_US`、`eng`、`english`、`inglés`、`ingles`、`英语`、`英文` |
| 西班牙语 | `es`、`es_ES`、`esp`、`spa`、`español`、`espanol`、`spanish`、`castellano`、`西班牙语`、`西班牙文` |
| 中文 | `zh`、`chinese`、`chino`、`中文`、`汉语`：脚本暂无中文界面，因此使用**英语**并给出提示 |

- 取值不区分大小写（`English`、`INGLÉS`）。
- 该参数会**在其他所有选项之前**读取，因此即使其他选项出错，错误信息也会以所选语言显示。它可以放在 `--` 之前的任意位置。
- 优先级：`--lang` > `GMX_RUNNER_LANG` > 西班牙语。
- 无法识别的值会使脚本停止，并以三种语言显示错误信息。
- GROMACS 自身的输出不会被翻译。文件名（`simulation_log_...`、`temp-press.xvg`、`Volumen.xvg` 等）不随语言变化，以免破坏依赖这些文件名的脚本。

> 提示：若想始终使用英文界面，可在 `~/.bashrc` 中加入 `export GMX_RUNNER_LANG=en`。

## 主要函数

### 1. 基础文件检测

`select_base_file()` 在 `Base/` 中查找，要求**恰好一个** `.top` 和**恰好一个** `.gro`。如果有多个，脚本会**中止并列出找到的文件**，而不是选择 `find` 返回的第一个。要显式选择：

```bash
./run.sh --top Base/system.top --gro Base/system.gro
```

如果缺少 `Base` 目录、`.top` 或 `.gro`，脚本会报错退出。内部两个路径都会转换为**绝对路径**，因此即使 `grompp` 在 `<目录>/<SIM>/` 中运行也能正确接收。

### 2. 日志与横幅

- `show_simulation_start_banner()` / `show_simulation_end_banner()`：全局横幅（结束横幅包含总耗时）。创建 `simulation_log_YYYY.MM.DD_HH.MM.SS.log`。
- `show_individual_simulation_start()` / `show_individual_simulation_end()`：每个模拟的横幅（类型、目录、状态和耗时）。
- `log_section_separator()`：日志中的分节符。
- `log_message()`：统一的日志函数，级别有 `INFO`、`SUCCESS`、`ERROR`、`WARNING` 和 `PROGRESS`。**每个 `WARNING` 都会使 `warning_count` 加一**。
- `log_summary()`：最终汇总。无错误也无警告时状态为 `✓ Success`；只有警告时为 `✓ Success (warnings: N)`；有错误时为 `✗ With errors (N)`。

### 3. 进度

- `render_global_bar()`：模拟开始行（`Sim N/T running · X/T processed`）。
- `report_queue_status()`：每个模拟结束后的队列状态（控制台 + 日志）。
- `queue_tag()`：附加到步数进度条上的 `· Sim N/T` 标签。
- `format_step_eta()`：附加到步数进度条上的 `· ETA ...` 标签（预计完成时间）。
- `render_step_bar()` / `render_bar()`：用 `█` 和 `░` 绘制的步数进度条，适应终端宽度。
- `draw_line()`：重绘当前行并处理控制台尺寸变化。
- `get_mdp_value()`：从 `.mdp` 读取值（`nsteps`、`integrator`）。
- `get_current_step_from_log()`：从日志获取当前步数。
- `run_mdrun_with_progress()`：在后台运行 `mdrun` 并保持进度条更新。如果输出不是终端，则交给 `run_mdrun()` 处理。

### 4. MDP 文件处理

- `parse_mdp_filename()`：`01-150-Base-MIN.mdp` → `01|150|Base|MIN`
- `find_and_sort_mdps()`：查找 `MDPs/` 中的 `.mdp` 文件并按数字排序。列表在开始时**只读取一次**，以便得知队列总数。

### 5. 路径处理

- `get_coordinate_file_path()`：解析输入的 `.gro`（`Base`、同一目录中的其他模拟，或其他目录中的模拟，例如从 `160` 引用 `150/NVT`）。
- `get_mdp_file_path()`：解析 `MDPs/` 中 `.mdp` 的路径。

### 6. 执行 GROMACS 命令

- `execute_gromacs_command()`：执行一个**以参数列表形式接收的命令（不使用 `eval`）**，在日志中记录标题（命令经 `printf '%q'` 转义）、结果和退出码。`gmx energy` 的选择通过标准输入发送。
- `run_grompp()`：`$GMX_EXE grompp -f ... -c ... -p ... -o ...`，除非明确授权（`--maxwarn` + `--maxwarn-reason`），否则**不使用 `-maxwarn`**。在适当情况下添加 `-t <上一阶段>.cpt`。如果 `grompp` 失败，`show_grompp_diagnostics()` 会在控制台显示找到的 `WARNING`/`ERROR` 块。
- `run_mdrun()`：执行由 `build_mdrun_cmd()` 构建的数组（无进度条模式）
- `run_energy()`：`$GMX_EXE energy`，选择通过标准输入传入；会检查其退出码。

### 7. 按能量项名称提取能量

`gmx energy` 菜单中的序号会随力场、恒温器/恒压器和系综而变化，因此**脚本不使用固定序号**，而是：

1. `probe_energy_terms()` 对 `.edr` 运行 `gmx energy`，只发送 `0`，让 GROMACS 打印能量项菜单后退出（测试用的 `.xvg` 写入临时目录并随后删除）。
2. 将菜单解析为 `序号|名称` 表。
3. `find_energy_term_index()` 按**名称**查找每个能量项，不区分大小写，并忽略末尾的单位（`Pressure (bar)` 等同于 `Pressure`）。匹配是精确的，因此 `Pressure` 不会与 `Pres.-DC-(bar)` 混淆。
4. `extract_energy_terms()` 用找到的序号组成选择，并调用 `gmx energy`。

根据模拟名的模式提取的内容：

| 模式 | 能量项 | 生成的文件 |
|---|---|---|
| `MIN*` | `Potential` | `potential.xvg` |
| `NPT*` | `Temperature`、`Pressure` 和 `Volume` | `temp-press.xvg`、`Volumen.xvg` |
| 其他（`ANE`、`NVT` 等） | `Temperature`、`Pressure` | `temp-press.xvg` |

**如果 `.edr` 中不存在某个能量项**，脚本**不会猜测序号**：它会记录一条列出缺失项的警告，只提取可用的能量项。如果一个都没有，就不生成该 `.xvg`，同样记录为警告。

**后处理**：只有当 `gmx energy` 以退出码 `0` 结束**且** `.xvg` 存在且非空时，`extract_energy_terms()` 才返回成功。失败会被记录为后处理失败（mdrun 仍标记为已完成，**不会重跑**），如果没有其他错误，运行以退出码 `2` 结束。

> 要查看脚本在你的系统中能看到哪些能量项：`echo 0 | gmx energy -f NPT.edr`。形如 `11  Potential` 的菜单行就是被解析的内容。

### 8. 校验、状态与续算

模拟**不会仅因为存在 `.tpr`、`.gro` 和 `.xvg` 就被视为已完成**。`classify_md_state()` 交叉检查多个来源，并将结果存入 `MD_STATE` / `MD_STATE_REASON`：

| 状态 | 含义 | 操作 |
|---|---|---|
| `NOT_STARTED` | 没有 `.tpr` | 从 `grompp` 开始运行 |
| `COMPLETED` | 日志包含 `Finished mdrun`，**`.log` 的最后一步达到 `.tpr` 中的 `nsteps`**（最小化只需 `mdrun` 已结束），且存在 `.gro` 和 `.edr` | 跳过 |
| `INTERRUPTED` | 有有效进度，但步数不足（例如日志中没有 `Finished mdrun`，或因信号在最后一步之前结束） | 如有 `.cpt`，用 `mdrun -cpi` 续算 |
| `FAILED` | 不一致：`.tpr` 与当前 `.mdp` 不匹配（`nsteps` 不同），有 `.gro`/`.edr` 却没有 `.log`，或日志显示已结束却缺少 `.gro`/`.edr` | **不做任何改动**：计为错误，需要人工检查 |

`nsteps` 和积分器通过 `gmx dump -s` 从 `.tpr` 读取（如果无法读取，则使用 `.mdp`）。此外，每次 `mdrun` 以退出码 `0` 结束后，脚本都会**再次检查**状态是否为 `COMPLETED`：`mdrun` 返回 `0` 但未到达最后一步会被视为失败。

**`check_and_continue_simulation()`** 返回四种代码：

| 代码 | 含义 |
|---|---|
| `0` | 就绪：已经完成，或续算成功（mdrun **和**能量） |
| `1` | 没有可续算的内容：从头运行 |
| `2` | **失败**：状态不一致，或尝试续算但失败 |
| `3` | `mdrun` 已完成，但能量提取失败（后处理） |

各种情况下的行为：

| 情况 | 操作 |
|---|---|
| `COMPLETED` 且有能量文件 | 跳过 |
| `COMPLETED` 但缺少 `.xvg` | 只重新提取能量（不重跑 `mdrun`）；失败则返回代码 `3` |
| `INTERRUPTED` 且有 `.cpt` | `mdrun -cpi` 从检查点继续（带进度条） |
| `INTERRUPTED` 且无 `.cpt` | 给出警告并重新开始 `mdrun` |
| `FAILED`，或续算失败（代码 `2`） | 计为错误，**不会从 `grompp` 重新开始**：保留 `.tpr` 和 `.cpt` |

如果想让失败或不一致的模拟从头开始，请手动删除其目录（例如 `rm -r 150/NPT`），然后重新运行 `./run.sh`。

#### 三种不同的连续性操作

| 你想做的事 | 脚本的做法 |
|---|---|
| **创建新阶段**（NVT → NPT） | `grompp -c <ref>.gro -t <ref>.cpt ...`（正常队列流程） |
| **恢复同一个**中断的阶段 | `mdrun -cpi <SIM>.cpt`（自动续算） |
| **延长已完成的**生产模拟 | `gmx convert-tpr -extend` + `mdrun -cpi`（`--extend` 模式） |

`grompp` 中的 `-t` **不等同于** `mdrun -cpi`，并且在系综发生变化的过渡中绝不会添加 `-cpi`。

#### 何时使用 `grompp -t`

仅用于参考不是 `Base` 的**新**阶段，并且**参考阶段和新阶段都使用动力学积分器**（`md`、`md-vv`、`md-vv-avek`、`sd`、`bd`），且存在 `<ref>/<REF>.cpt`。这一点会写入日志。如果其中任一阶段是最小化，则不使用（并给出提示信息）。如果缺少参考阶段的 `.cpt`，或新的 `.mdp` 设置了 `gen-vel = yes`（会重新生成速度，使部分连续性失效），会记录一条**警告**。`.mdp` 参数（`continuation`、`gen-vel`、恒温器、恒压器等）必须与新阶段一致：脚本不会修改它们。

### 9. 单个模拟

`run_simulation_from_mdp()` 负责编排每个新模拟：横幅 → 检查 `.gro`、`.top` 和 `.mdp` → 决定是否使用 `-t` → 创建目录 → `grompp` → 带进度条的 `mdrun` → 检查状态是否为 `COMPLETED` → 提取能量 → 带耗时的结束横幅。返回 `0`（全部成功）、`1`（`grompp`/`mdrun` 失败）或 `3`（`mdrun` 成功，`gmx energy` 失败）。传给 GROMACS 的所有路径都是绝对路径。

### 10. 参数、GROMACS 选择与 `mdrun` 参数

- 语言：`L "español" "English"` 返回当前语言的文本；`normalize_lang()` / `set_ui_lang()` 在处理其他参数之前解析 `--lang`（及其别名）。
- 参数解析：把脚本选项（`--gmx`、`--launcher`、`--allow-risky`、`--lang`、`--help`）与 `mdrun` 参数分开，后者保存在 `MDRUN_USER_ARGS` 数组中。
- `check_user_flags()`：拒绝由脚本管理的参数（`MANAGED_FLAGS`）以及会破坏队列的参数（`RISKY_FLAGS`，原因见 `risky_reason()`）。
- `gmx_describe()`：运行 `--version` 确认可执行文件是 GROMACS，并返回版本、MPI 类型、GPU 和精度。
- `select_gromacs()`：按 `--gmx` > `GMX_BIN` > `PATH` 搜索的优先级选择，去除重复链接，有多个时询问用户。设置 `GMX_EXE`、`GMX_INFO` 和 `GMX_MPI_KIND`。
- `validate_mdrun_flags()`：用所选 GROMACS 版本的解析器检查参数（见上文）。
- `build_mdrun_cmd()`：按以下顺序构建**全局数组 `MDRUN_CMD`**：launcher（数组）、可执行文件、脚本默认参数（`-v`、`-pin auto`）、`-deffnm`、内部参数（续算时的 `-cpi`）以及用户参数。不使用 `eval`：数组的每个元素都是字面参数，通过 `"${MDRUN_CMD[@]}"` 执行。
- `dependency_check()`：根据参考阶段的状态决定某个阶段能否启动（见[阶段间依赖](#阶段间依赖)）。
- `run_extend_mode()`：实现 `--extend`（见[延长模式](#延长模式--extend)）。

## 阶段间依赖

每个模拟依赖于其**参考**（`.mdp` 文件名中的 `参考` 字段）。启动之前，`dependency_check()` 会检查该参考是否就绪：

| 参考的状态 | 结果 |
|---|---|
| `Base` | 始终可用 |
| 本次运行中成功结束，或之前已完成 | 继续 |
| `mdrun` 已完成但 `gmx energy` 失败 | 继续（`.gro` 和 `.cpt` 有效） |
| 失败或被阻塞 | 该阶段标记为**阻塞**，不运行 |
| 在队列中但尚未处理 | 阻塞（请检查 `.mdp` 文件的编号） |
| 不在本队列中（例如从 `160` 引用 `150/NVT`） | 必须在磁盘上为 `COMPLETED` |

```text
01 MIN  -> OK
02 NVT  -> 失败
03 NPT  -> 依赖 02：阻塞（不启动）
04 另一温度下的 NVT，相互独立 -> 继续
```

使用 `--stop-on-error` 时采用简单策略：第一次失败就停止整个队列，其余模拟计为未运行。

## 退出码

| 代码 | 含义 |
|---|---|
| `0` | 全部成功 |
| `1` | 有模拟失败、被阻塞，或队列被停止（`--stop-on-error`） |
| `2` | 模拟都已完成，但只有后处理（`gmx energy`）失败 |

这样，调度系统、`cron` 或其他脚本就能区分全局成功和失败。例如：`./run.sh && echo "queue OK"`。日志汇总会分别列出错误、后处理失败和被阻塞的模拟。

## 延长模式（`--extend`）

在不开始独立轨迹的情况下延长一个**已经完成**的生产模拟。这是一个独立模式：不处理队列。

```bash
# 为已完成全部步数的 NPT 追加 15 ns（15000 ps）
./run.sh --lang en --extend 150/NPT --extend-ps 15000 -ntmpi 1 -ntomp 8 -nb gpu
```

按顺序执行：

1. 检查 `150/NPT/NPT.tpr` 和 `NPT.cpt` 是否存在、积分器是否为动力学积分器、模拟是否为 `COMPLETED`（如果是中断状态，请用普通的 `./run.sh` 续算）。
2. 创建带时间戳的备份：`NPT.pre-extend_<日期>.tpr` 和 `.cpt`。
3. 运行 `gmx convert-tpr -s NPT.tpr -extend <ps> -o NPT.extend_tmp.tpr`，**仅在成功时**替换 `NPT.tpr`。
4. 在 `NPT.extended` 中记录这次延长（这样正常队列不会把延长后的 `nsteps` 误认为与 `.mdp` 不一致）。
5. 用 `mdrun -cpi NPT.cpt` 继续运行（追加到已有文件），检查状态是否为 `COMPLETED`，并重新提取能量。

`--extend-ps` 的单位是**皮秒**。日志保存为 `simulation_log_extend_YYYY.MM.DD_HH.MM.SS.log`。退出码同上，为 `0`、`1` 或 `2`。

## 建议的测试

在正式使用之前，建议在**独立的测试目录**（不要在 CB15 的正式目录中）用非常短的模拟进行验证：

| 测试 | 预期结果 |
|---|---|
| 名称/路径含空格或特殊字符 | 作为字面数据处理，不使用 `eval` |
| 一个真实的 `grompp` `WARNING` | 该阶段停止，日志显示诊断信息 |
| 模拟 `mdrun` 失败 | 被记录，全局退出码非零 |
| 有部分文件的未完成计算 | **不会**被判定为 `COMPLETED` |
| NVT → NPT | `grompp` 接收上一阶段 `.cpt` 的 `-t`，且 `.mdp` 一致 |
| 中断某阶段后重新运行 | 从其 `.cpt` 继续，不覆盖之前的工作 |
| `gmx energy` 失败 | 报告为后处理失败；不重跑 `mdrun` |
| `--lang en` / `--lang es` | 所有信息、日志和 `--help` 以所选语言显示 |

脚本逻辑已用模拟的 `gmx`（不做真实计算）针对上述场景进行了检查；**仍需用真实 GROMACS 运行一段很短的动力学进行验证**，尤其是你所用版本中 `gmx dump` 的格式以及 `.log` 中 `Step Time` 表的格式。

## 执行流程

1. **初始化**：先读取语言，再读取其他参数，检测/选择 GROMACS 并校验 `mdrun` 参数；然后检查 `Base/`，启动日志（记录所用的 GROMACS 和参数），列出并排序 `.mdp` 文件，计算队列总数。
2. **按编号顺序循环**：对每个 `.mdp` 计算其在队列中的位置，并决定跳过、续算还是运行。
3. **每个模拟**：检查依赖 → 状态分类（`COMPLETED` / `INTERRUPTED` / `FAILED`）→ `grompp`（适当时带 `-t`）→ `mdrun`（步数进度条 + 队列位置 + ETA）→ 检查最后一步 → 按名称提取能量。
4. **每个模拟之后**：记录队列状态（`Queue: N/T processed`）。
5. **结束**：汇总成功的模拟、错误、后处理失败、被阻塞的模拟和警告，显示带总耗时的结束横幅，并返回**全局退出码**（`0`、`1` 或 `2`）。

## 运行示例

### MDP 文件

1. `01-150-Base-MIN.mdp` – 从基础坐标开始的能量最小化
2. `02-150-MIN-ANE.mdp` – 从最小化开始的退火
3. `03-150-ANE-NPT.mdp` – 从退火开始的 NPT 平衡
4. `04-150-NPT-NVT.mdp` – 从 NPT 开始的 NVT 生产模拟
5. `05-160-150_NVT-NVT.mdp` – 在 `160` 中从 `150/NVT` 开始的生产模拟

### 运行

```bash
chmod +x run.sh
./run.sh --lang en
```

### 预期输出（第 2 个模拟运行期间）

```
[2026-01-15 10:44:50] [PROGRESS] Queue: 1/5 processed (20%) · ✓ 1  ✗ 0
[2026-01-15 10:44:50] [PROGRESS] Processing [02] (2/5): 150 - ANE (Reference: MIN)

╔════════════════════════════════════════════╗
          START - ANNEALING
╠════════════════════════════════════════════╣
  Date: 2026-01-15 10:44:50
  Folder: 150
  Simulation: ANE
╚════════════════════════════════════════════╝
Sim 2/5 running · 1/5 processed (20%)
██████████████░░░░░░░░░░░░░░░░  46%  Step 4600/10000 · Sim 2/5 · ETA Thu 15 Jan · 11:02:38
```

## 日志文件

`simulation_log_YYYY.MM.DD_HH.MM.SS.log` 包含横幅、执行的命令、GROMACS 的完整输出（包括 `mdrun -v` 的输出）、耗时、错误、警告、每个模拟后的队列状态以及最终汇总。日志中脚本自身的信息使用所选语言。

```bash
tail -f simulation_log_2026.01.15_10.45.00.log
```

## 依赖

- 已安装 **GROMACS**，且可在 `PATH` 中找到（`gmx`、`gmx_mpi`、`gmx-2025` 等），或用 `--gmx` 指定。如果通过 `GMXRC` 加载，请在运行脚本之前加载
- **Bash 4.3** 或更高版本（`mapfile` 和数组负索引）
- `awk`、`find`、`sed`、`grep`、`tail`、`sort`、`cp`、`mv`、`tput`、`mktemp`、`timeout`、`readlink` 以及 GNU `date`（`date -d`，ETA 使用），在 WSL2/Ubuntu 中默认可用
- 除 `grompp`、`mdrun` 和 `energy` 外还会用到的 GROMACS 工具：`gmx dump`（从 `.tpr` 读取 `nsteps` 和积分器）和 `gmx convert-tpr`（仅 `--extend` 使用）
- 仅针对多 rank 的 MPI 版本：`mpirun`（或你所在集群的启动器）以及 `--launcher`

## 用法

```bash
chmod +x run.sh

# 基本用法，英文界面（若有多个 GROMACS 会询问使用哪个）
./run.sh --lang en

# 带 mdrun 参数
./run.sh --lang en -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v

# 无人值守运行（无进度条；进度写入日志）。
# 没有终端时无法询问，因此安装多个 GROMACS 时必须使用 --gmx
nohup ./run.sh --lang en --gmx gmx -ntomp 8 -nb gpu > output.txt 2>&1 &
tail -f simulation_log_*.log

# 显式选择拓扑/坐标（当 Base/ 中有多个 .top 或 .gro 时）
./run.sh --lang en --top Base/system.top --gro Base/system.gro

# 接受某个特定的 grompp 警告（会连同原因一起记录）
./run.sh --lang en --maxwarn 1 --maxwarn-reason "Non-zero net charge reviewed and accepted"

# 第一次失败时停止整个队列
./run.sh --lang en --stop-on-error

# 将已完成的模拟延长 15 ns
./run.sh --lang en --extend 150/NPT --extend-ps 15000 -ntmpi 1 -ntomp 8 -nb gpu

# 西班牙语界面（默认）
./run.sh
```

完整帮助：`./run.sh --lang en --help`

## 更新日志

### 最新版本（ETA 与多语言）

- **ETA**：步数进度条显示当前模拟的预计完成时间（`ETA Wed 02 Dec · 14:30:12`，若在另一天结束则带 `(+Nd)`）。
- **日志文件名**：`simulation_log_YYYY.MM.DD_HH.MM.SS.log`（以及 `simulation_log_extend_YYYY.MM.DD_HH.MM.SS.log`），更易阅读。
- **多语言**：`--lang es|en`（参数名和取值可用西班牙语、英语和中文书写）以及 `GMX_RUNNER_LANG` 变量。README 提供英文、西班牙文和中文版本。

### 技术评审中的修正

**关键**优先级
- **默认移除 `-maxwarn 1`**：`grompp` 遇到任何 `WARNING` 都会停止并显示诊断信息。接受警告需要 `--maxwarn N --maxwarn-reason "..."`，并会被记录。
- **完成检测**：用基于 `.tpr`、`.log` 最后一步、`Finished mdrun` 以及与 `.mdp` 一致性的 `COMPLETED` / `INTERRUPTED` / `FAILED` 分类，取代了仅检查文件是否存在的做法。
- **NVT → NPT 连续性**：从动力学阶段串接的新阶段在适当时使用 `grompp -t <上一阶段>.cpt`。

**高**优先级
- **移除 `eval`**：命令和 `--launcher` 均以 Bash 数组构建。
- **全局退出码**：有错误或阻塞时为 `1`，只有后处理失败时为 `2`。
- **依赖**：失败的阶段会阻塞依赖它的阶段；`--stop-on-error` 会停止整个队列。

**中等 / 简单 / 未来**优先级
- 默认值 **`-pin o` → `-pin auto`**；`-pin` 需要完整的值（`auto`、`on`、`off`）。
- **`Base/` 选择**：恰好一个 `.top` 和一个 `.gro`，或使用 `--top` / `--gro`。
- **`gmx energy`**：检查其退出码，失败视为后处理问题，不重跑 `mdrun`。
- **`--extend` 模式**：使用 `gmx convert-tpr -extend`，与“新阶段”和“续算”分开。

需要注意的行为变化
- `.tpr` 与当前 `.mdp` 不匹配（`nsteps` 不同）的模拟现在会被标记为 `FAILED`，而不是作为已完成跳过。
- 传给 GROMACS 的路径均为绝对路径。
- 当存在多个 `.top`/`.gro` 时，不再默默地选择第一个。

### 上一版本（可配置的 GROMACS）

- **GROMACS 检测与选择**：不再默认使用 `gmx`。查找 `PATH` 中所有 `gmx*`，用 `--version` 验证，有多个时询问用户（或用 `--gmx` / `GMX_BIN` 指定）。所选可执行文件用于 `grompp`、`mdrun` 和 `energy`。
- **命令行传递 `mdrun` 参数**：任何单横线参数都会传给每个模拟的 `mdrun`，包括从检查点续算。默认值（该版本为 `-v -pin o`；现在为 `-v -pin auto`）仅在用户未设置时生效。
- 启动队列前用 GROMACS 自身**校验参数**，并拒绝由脚本管理的参数（`-s`、`-deffnm`、`-cpi` 等）或会破坏流程的参数（`-maxh`、`-nsteps`、`-noappend`、多重模拟）。`--allow-risky` 允许后者。
- **支持 MPI 版本**：使用 `--launcher "mpirun -np N"`，参数与版本类型不符时给出提示。
- **内置帮助**：`--help`。
- 日志记录所选的 GROMACS、其版本以及使用的参数。

### 更早版本

- **全局队列**：现在每个模拟结束后报告百分比（`Queue: N/T processed`），并统计成功和失败数量。步数进度条包含 `· Sim N/T`，开始行明确说明统计的是已处理的模拟。
- **警告**：每次 `log_message "WARNING"` 都会使 `warning_count` 加一，因此最终汇总不再总是显示 0。
- **续算**：失败时不再从 `grompp` 重新开始；计为错误，并保留 `.tpr` 和 `.cpt`。
- **能量**：在 `.edr` 中按名称查找能量项，而不是使用固定序号（10、15、17、22）。
- **汇总**：有警告但无错误时，结束横幅显示 `✓ Success (warnings: N)`。

该系统能够以可重复、自动化的方式组织和运行复杂的模拟流程，并提供可视化的进度跟踪以及每一步状态的校验。
