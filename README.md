# GROMACS Automated Simulation Runner

<p align="center">
  <img src="assets/GROMACS_Automated_Simulation_Banner.png" width="100%" alt="GROMACS_Automated_Simulation_Banner.png">
</p>

<p align="center">
  <b>Language:</b> <b>English</b> · <a href="README.es.md">Español</a> · <a href="README.zh-CN.md">中文</a>
</p>

## Overview

A Bash script that automates running a queue of molecular dynamics simulations with GROMACS. The order, the working folder and the input coordinates of each simulation are defined only by the **names of the `.mdp` files**. While it runs, it shows a **real-time progress bar** of the current `mdrun` step, an **estimated finish time (ETA)**, **where in the queue** the process is and, after each simulation, the **overall queue status**.

> The script interface is in Spanish by default. Run it with **`--lang en`** (or set `GMX_RUNNER_LANG=en`) to get every message, the log and `--help` in English. See [Interface language](#interface-language---lang).

## Key Features

- **Spanish or English interface** with `--lang es|en`; the flag and its value can be written in English, Spanish or Chinese (`--language english`, `--idioma inglés`, `--语言 英语`)
- **Live progress bar** of the `mdrun` step (`current step / nsteps`), with percentage and queue position (`Sim 2/6`)
- **Estimated finish time (ETA)** of the running simulation, computed from the measured `mdrun` speed (`ETA Wed 02 Dec · 14:30:12`)
- **Queue status** when each simulation starts and ends (`Queue: 2/6 processed (33%)`), with success and error counters
- **Automatic detection** of the topology and coordinate files in `Base/`
- **GROMACS detection and selection**: looks for every `gmx*` executable in the `PATH` (`gmx`, `gmx_mpi`, `gmx-2025`, ...) and, if there is more than one, **asks which one to use**, showing version, MPI type, GPU and precision
- **`mdrun` flags from the command line**: `./run.sh -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v` passes those parameters to `mdrun` in every simulation of the queue
- **Early flag validation**: flags are checked against your GROMACS version before anything is launched, and the ones that would break the queue (`-maxh`, `-nsteps`, `-noappend`...) are rejected
- **Execution order by numbering** of the `.mdp` files
- **Safe resuming** of interrupted simulations (`.cpt` checkpoint): if resuming fails, the simulation is **not** restarted from scratch and the `.tpr` is not overwritten
- **Energy extraction by term name** (not by a fixed index), compatible with any force field or ensemble
- **Energy safeguard**: if `mdrun` already finished but the `.xvg` files are missing, only the energies are re-extracted
- **No `eval`**: GROMACS commands (and the `--launcher`) are built as **Bash arrays**; names with spaces or special characters travel as literal arguments, never as code
- **Strict `grompp`**: no `-maxwarn` by default, any `WARNING` stops the stage and its diagnostics are shown and kept in the log. Accepting warnings requires `--maxwarn N --maxwarn-reason "..."` and the reason is recorded
- **Real state of each simulation** (`COMPLETED` / `INTERRUPTED` / `FAILED`): decided from the `.tpr`, the `mdrun` `.log` (final step reached) and consistency with the `.mdp`, not from the mere existence of files
- **Continuity between stages**: when a new stage is created from a previous dynamics run, `grompp` receives `-t <previous stage>.cpt` when appropriate
- **Dependencies between stages**: if a stage fails, only the stages that depend on it are blocked (or the whole queue with `--stop-on-error`)
- **Global exit code** other than zero if something failed (see [Exit codes](#exit-codes))
- **Separate post-processing**: a `gmx energy` failure is not confused with an `mdrun` failure and does not force a finished dynamics run to be repeated
- **Explicit selection of `Base/`**: requires a single `.top` and a single `.gro`, or they are given with `--top` / `--gro`
- **Extension mode** (`--extend`): extends an already completed simulation with `gmx convert-tpr -extend`
- **Real warning counter**: the final summary counts every recorded `WARNING`
- **Full logging** with banners and a timestamped log file
- **Bar adapts** to the console width, even if the window is resized while running
- **Non-interactive mode**: if output is redirected (cron, `nohup`, `> file`), the bars are disabled; the queue status still goes to the console and the log

## Required File Structure

```
project/
├── Base/
│   ├── system.top           # Topology file
│   └── system.gro           # Initial coordinate file
├── MDPs/                    # Simulation parameter files
│   ├── 01-150-Base-MIN.mdp
│   ├── 02-150-MIN-ANE.mdp
│   ├── 03-150-ANE-NPT.mdp
│   ├── 04-150-NPT-NVT.mdp
│   ├── 05-160-150_NVT-NVT.mdp
│   └── ...
└── run.sh                   # Main script
```

## MDP File Naming System

Format: `number-folder-reference-simulation.mdp`

| Field | Meaning | Example |
|---|---|---|
| `number` | Execution order | `01`, `02`, `03`... |
| `folder` | Directory where the simulation runs | `150`, `160` |
| `reference` | Source of the input coordinates (`Base` or a previous simulation) | `Base`, `MIN`, `150_NVT` |
| `simulation` | Name/type of the simulation | `MIN`, `ANE`, `NPT`, `NVT` |

### Examples

- `01-150-Base-MIN.mdp` → First simulation, folder `150`, starts from the `Base` coordinates, type `MIN`
- `05-160-150_NVT-NVT.mdp` → Fifth simulation, folder `160`, starts from `150/NVT/NVT.gro`, type `NVT`

### Parsing rules

- The name is split on `-`: first field = number, second = folder, last = simulation name, and whatever is in between = reference.
- In the reference, the underscore `_` becomes `/` (that is why `150_NVT` points to `150/NVT`).
- The simulation name (last field) determines which energies are extracted. It accepts suffixes, for example `NPT.Berendsen` or `NPT.Parrinello`, which are treated like `NPT`.
- Since `-` is the separator, **it must not be used inside any field**.

## Generated Folder Structure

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

## Progress and Queue Status

There are three elements, all with the same convention: **the queue percentage counts simulations that have already finished** (successfully or with errors), never the one that is running. The examples below are shown with `--lang en`.

### 1. Start line (terminal only)

Printed below the start banner of each simulation:

```
Sim 2/6 running · 1/6 processed (16%)
```

### 2. `mdrun` step bar (terminal only)

Repainted every second on a single line, it includes the queue position and the ETA:

```
██████████████░░░░░░░░░░░░░░░░  46%  Step 4600/10000 · Sim 2/6 · ETA Wed 02 Dec · 14:30:12
```

When it finishes:

```
██████████████████████████████ 100%  ✓ Step 10000/10000 · Sim 2/6
```

In minimizations (`steep`, `cg`, `l-bfgs`), which can converge before reaching `nsteps`:

```
██████████████████████████████ 100%  ✓ Finished at step 312 (max. 5000) · Sim 1/6
```

If the `.mdp` does not define `nsteps`, only the step counter is shown, without a bar.

### 3. Queue status after each simulation (console and log)

Recorded after **every** simulation, whether it was run, skipped because it was complete, resumed or failed:

```
[2026-01-15 11:02:40] [PROGRESS] Queue: 2/6 processed (33%) · ✓ 2  ✗ 0
...
[2026-01-15 14:30:05] [PROGRESS] Queue: 6/6 processed (100%) · ✓ 6  ✗ 0 · queue finished
```

Since `✓` counts successful simulations and `✗` failed ones, a `6/6` with errors is not mistaken for a full success. If there are `gmx energy`-only failures, `⚠ N (gmx energy only)` is added, and if there are stages blocked by dependencies, `⊘ N blocked`.

### How the current step is computed

1. `nsteps` and `integrator` are read from the `.mdp` (comments, letter case and the difference between `-` and `_` in the keys are ignored).
2. `gmx mdrun -v` is launched **in the background** and its output goes to the log file.
3. Every second the current step is determined by combining two sources and taking the larger one:
   - the `-v` output of `mdrun` in the script log (formats `step N, will finish...`, lines with a domain decomposition prefix, and `Step= N, Dmax=` in minimization);
   - the `Step Time` table of the GROMACS `.log` itself (updated every `nstlog` steps).
4. The bar is redrawn using the available width. If the window is resized (`SIGWINCH`), it is cleared and redrawn immediately.

### Estimated finish time (ETA)

Next to the steps, the approximate time at which the running simulation will finish is shown:

```
████████████░░░░░░░░  60%  Step 30000/50000 · Sim 2/6 · ETA Wed 02 Dec · 14:30:12
```

(In Spanish: `ETA Mié 02/12 · 14:30:12`.)

- It is computed from the **measured** `mdrun` speed: `remaining steps × (elapsed time / steps done)`, using the first observed step as the reference. This way, neither the `mdrun` start-up time nor the steps already done before a restart from a `.cpt` are counted.
- During the first seconds (or until the step advances) `ETA calculating…` is shown.
- If the simulation finishes on another day, `(+Nd)` is added, e.g. `ETA Sat 05 Dec · 03:10:44 (+3d)`.
- It is not shown in minimizations (`steep`, `cg`, `l-bfgs`), because they can converge long before `nsteps`, nor when `nsteps` is not defined.

## GROMACS Selection

At start-up, the script walks the `PATH` looking for `gmx*` executables and checks that they **really are GROMACS** by running `--version` (unrelated files with a similar name are discarded). Links to the same binary (for example `/bin` → `/usr/bin`) are counted only once.

| Situation | Behavior |
|---|---|
| `--gmx <name\|path>` or the `GMX_BIN` variable is given | That executable is used (it has priority over the automatic search) |
| **One** is found | It is used directly |
| **Several** are found and there is a terminal | A menu is shown to choose |
| **Several** are found and there is no terminal (`nohup`, `cron`) | Error: it cannot ask; `--gmx` must be given |
| None is found | Error with instructions (load `GMXRC` or use `--gmx`) |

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

The chosen executable is used in **every** command of the script (`grompp`, `mdrun` and `energy`) and is recorded in the log together with its version.

> If you have two installations with the same name (`gmx` in two directories), the menu lists them separately with their path. To choose one without the menu, pass the full path: `--gmx /opt/gromacs-2025/bin/gmx`.

### MPI builds

- A **thread-MPI** build (the usual `gmx`) uses `-ntmpi` / `-nt` to distribute the ranks.
- A **real MPI** build (`gmx_mpi`) does not accept `-ntmpi` or `-nt`; the ranks are set when launching with `mpirun`. That is what `--launcher` is for:

```bash
./run.sh --gmx gmx_mpi --launcher "mpirun -np 4" -ntomp 2
```

If you select a real MPI build without `--launcher`, `mdrun` runs with 1 rank (the script warns about it). If you pass `-ntmpi` or `-nt` with a real MPI build, it also warns.

The `--launcher` is **split on spaces into an argument array** (quotes and shell characters are not interpreted). If you need arguments with spaces or more complex logic, use a small wrapper script and pass it as the launcher.

## `mdrun` Flags

Everything written when launching the script that is **not** an option of the script itself is passed as is to `gmx mdrun`, in **every** simulation of the queue (including resuming from a checkpoint):

```bash
./run.sh -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v -stepout 250000
```

is equivalent, in each simulation, to:

```bash
gmx mdrun -s <SIM>.tpr -deffnm <SIM> -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v -stepout 250000 > log
```

where `-s`, `-deffnm`, the log and the paths are already handled by the script.

### Rules

- **Default values**: without flags, the script uses `-v -pin auto`. If you pass `-v`/`-nov` or `-pin ...`, the user value replaces the script's (it is not duplicated). `-pin` requires a **full value** (`auto`, `on` or `off`): abbreviations such as `-pin o` are ambiguous and the script rejects them before starting.
- **Literal arguments**: your flags are stored in an array and reach `mdrun` as is; they are not reinterpreted as shell code (for example, `-cpt '5; touch x'` is a single argument).
- **Script options** use a double dash (`--gmx`, `--launcher`, `--allow-risky`, `--lang`, `--help`); **`mdrun` flags use a single dash**. You can use `--` to separate them explicitly: `./run.sh --gmx gmx -- -ntomp 8`.
- **Validation with GROMACS itself**: before the first simulation, the script runs `mdrun <your flags> -s <nonexistent>` in a temporary directory. The GROMACS parser rejects unknown flags or invalid values before looking for the `.tpr`, so a typo is detected in seconds and not when the queue reaches stage 3. Since it uses your real GROMACS, it respects flags that change between versions and hidden flags.
- **Relative paths**: `mdrun` runs inside `<folder>/<SIM>/`, so a relative path in a flag (for example `-table`) is resolved from there. Use absolute paths.
- **Flags are global**: they apply equally to minimization, annealing, NPT and NVT. There are no per-stage flags.

### Flags the script does not allow

| Flag | Status | Reason |
|---|---|---|
| `-s`, `-deffnm`, `-cpi`, `-cpo`, `-o`, `-x`, `-c`, `-e`, `-g` | Always rejected | The script manages the files of each simulation and resuming (`-cpi` is added only when continuing) |
| `-maxh` | Rejected (unless `--allow-risky`) | `mdrun` stops early with exit code 0: the script would treat it as completed and the next stage would use a half-finished `.gro` |
| `-nsteps` | Rejected (unless `--allow-risky`) | Overrides the `nsteps` of the `.mdp`; the progress bar and the completeness check become unreliable |
| `-noappend` | Rejected (unless `--allow-risky`) | Splits the output into `.partNNNN` and breaks resuming and the detection of completed simulations |
| `-rerun` | Rejected (unless `--allow-risky`) | Does not run dynamics: it only recomputes the energies of a trajectory |
| `-multidir`, `-replex`, `-nex`, `-reseed` | Rejected (unless `--allow-risky`) | Multi-simulation / replica exchange: the queue workflow does not support it |
| `-nov` | Allowed with a warning | Without `-v` the bar is only updated from the GROMACS `.log` (every `nstlog` steps) |

### `mdrun` flag reference

List based on `gmx mdrun -h` from GROMACS 2023, checked against the documentation of recent versions (2024-2026). **The available flags depend on the version**; the exact list for yours is shown by `gmx mdrun -h`, and the script applies it automatically when validating.

Legend: ✓ can be passed · ⛔ managed by the script · ⚠ only with `--allow-risky`.

#### Threads, ranks and affinity

| Flag | Values (default) | Description | |
|---|---|---|---|
| `-nt` | int (0 = automatic) | Total number of threads to start | ✓ |
| `-ntmpi` | int (0) | Number of thread-MPI ranks (thread-MPI builds only) | ✓ |
| `-ntomp` | int (0) | OpenMP threads per rank | ✓ |
| `-ntomp_pme` | int (0 = same as `-ntomp`) | OpenMP threads per PME rank | ✓ |
| `-npme` | int (-1 = automatic) | Ranks dedicated to PME | ✓ |
| `-pin` | `auto` / `on` / `off` | Pin threads to cores (affinity) | ✓ |
| `-pinoffset` | int (0) | First logical core to pin the first thread to | ✓ |
| `-pinstride` | int (0 = minimize threads per physical core) | Distance between pinned threads | ✓ |

> If you launch several simulations at once on the same machine, use `-pin off` or spread them with `-pinoffset`, so they do not compete for the same cores.

> The script uses `-pin auto` by default (GROMACS decides whether to pin). If you want to pin explicitly, pass `-pin on`; the script review mentions that for CB15 on the RTX 4090 Laptop `-pin on` has been tested together with `-ntmpi 1 -ntomp 8`.

#### CPU / GPU work split

| Flag | Values (default) | Description | |
|---|---|---|---|
| `-nb` | `auto` / `cpu` / `gpu` | Non-bonded interactions | ✓ |
| `-pme` | `auto` / `cpu` / `gpu` | PME computation | ✓ |
| `-pmefft` | `auto` / `cpu` / `gpu` | PME FFT | ✓ |
| `-bonded` | `auto` / `cpu` / `gpu` | Bonded interactions | ✓ |
| `-update` | `auto` / `cpu` / `gpu` | Integration and constraints | ✓ |
| `-nbfe` | `auto` / `cpu` / `gpu` | Perturbed non-bonded interactions (free energy). Recent versions only | ✓ |
| `-gpu_id` | string | IDs of the GPUs available to use (e.g. `01`) | ✓ |
| `-gputasks` | string | Explicit mapping of each task (PP and PME) to a GPU | ✓ |

> Since flags apply to **every** stage, be careful with `-update gpu`: it is not supported by minimizers (`steep`, `cg`, `l-bfgs`) and would make the minimization stage of the queue fail. `-nb gpu` and `-pme gpu` are the ones usually used for the whole queue.

#### Domain decomposition and load balancing

| Flag | Values (default) | Description | |
|---|---|---|---|
| `-dd` | 3 integers (`0 0 0` = optimize) | Domain decomposition grid, e.g. `-dd 2 2 1` | ✓ |
| `-ddorder` | `interleave` / `pp_pme` / `cartesian` | Rank order in DD | ✓ |
| `-[no]ddcheck` | (yes) | Check all bonded interactions with DD | ✓ |
| `-rdd` | real (0) | Maximum distance for bonded interactions with DD (nm) | ✓ |
| `-rcon` | real (0) | Maximum P-LINCS distance (nm) | ✓ |
| `-dlb` | `auto` / `no` / `yes` | Dynamic load balancing | ✓ |
| `-dds` | real (0.8) | Initial DD cell size margin for load balancing | ✓ |

#### Performance and reproducibility

| Flag | Values (default) | Description | |
|---|---|---|---|
| `-nstlist` | int (0 = automatic) | Sets `nstlist` when using the Verlet buffer | ✓ |
| `-[no]tunepme` | (yes) | Optimize the PME load between PP/PME or GPU/CPU | ✓ |
| `-[no]reprod` | (no) | Avoid optimizations that affect binary reproducibility | ✓ |

#### Screen output, checkpoints and control

| Flag | Values (default) | Description | |
|---|---|---|---|
| `-[no]v` | (no) | Show per-step progress. The script enables it by default (the progress bar uses it) | ✓ |
| `-pforce` | real (-1) | Print forces larger than this value (kJ/mol·nm) | ✓ |
| `-cpt` | real (15) | Checkpoint interval (minutes) | ✓ |
| `-[no]cpnum` | (no) | Keep and number checkpoints | ✓ |
| `-xvg` | `xmgrace` / `xmgr` / `none` | Format of the `.xvg` files | ✓ |
| `-[no]append` | (yes) | Append to previous files when continuing from a checkpoint | ✓ |
| `-nsteps` | int (-2 = the one in the `.mdp`) | Number of steps (overrides the `.mdp`) | ⚠ |
| `-maxh` | real (-1) | Stop after 0.99 × this time (hours) | ⚠ |
| `-replex`, `-nex`, `-reseed` | int | Replica exchange | ⚠ |

#### Optional input files

| Flag | Description | |
|---|---|---|
| `-s` | `.tpr` file | ⛔ |
| `-cpi` | Input checkpoint (the script adds it when resuming) | ⛔ |
| `-table`, `-tablep`, `-tableb` | Potential tables (non-bonded, pairs and bonded) | ✓ |
| `-ei` | Essential dynamics (`.edi`) | ✓ |
| `-awh` | Initial AWH parameters | ✓ |
| `-plumed` | PLUMED file (PLUMED builds only) | ✓ |
| `-membed`, `-mp`, `-mn` | Protein insertion into a membrane | ✓ |
| `-rerun` | Trajectory to reprocess | ⚠ |
| `-multidir` | Multi-simulation directories | ⚠ |

#### Output files

| Flag | Description | |
|---|---|---|
| `-o`, `-x`, `-c`, `-e`, `-g`, `-cpo` | `.trr` and `.xtc` trajectories, final structure, energies, log and checkpoint | ⛔ |
| `-deffnm` | Base name of all files | ⛔ |
| `-dhdl`, `-field`, `-tpi`, `-tpid`, `-eo`, `-px`, `-pf`, `-ro`, `-ra`, `-rs`, `-rt`, `-mtx`, `-if`, `-swap` | Specialized outputs (free energy, electric field, pulling, rotation, Hessian, IMD, ion swapping) | ✓ |

#### Hidden flags (accepted even though they do not appear in `-h`)

Shown with `gmx -hidden mdrun -h`. The most useful ones:

| Flag | Description | |
|---|---|---|
| `-stepout` | How often (in steps) `-v` prints the estimated remaining time (default 100) | ✓ |
| `-resetstep`, `-[no]resethway` | Reset the performance counters (useful for benchmarks) | ✓ |
| `-ddcsx`, `-ddcsy`, `-ddcsz` | DD cell positions per dimension | ✓ |
| `-imdport`, `-[no]imdwait`, `-[no]imdterm`, `-[no]imdpull` | Interactive Molecular Dynamics | ✓ |

> In GROMACS 2023 `-stepout` is hidden but accepted. If a later version removes it, the script validation will report it as an unknown flag before starting.

### Examples

```bash
# A single GROMACS build, full GPU, 8 OpenMP threads
./run.sh --lang en -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v

# Choose the executable without the menu
./run.sh --lang en --gmx gmx_mpi --launcher "mpirun -np 4" -ntomp 2

# Two GPUs: one PP rank on GPU 0 and one PME rank on GPU 1
./run.sh --lang en -ntmpi 2 -ntomp 4 -nb gpu -pme gpu -npme 1 -gputasks 01

# Unattended run (with several GROMACS installed, --gmx must be given)
nohup ./run.sh --lang en --gmx gmx -ntmpi 1 -ntomp 8 -nb gpu -pme gpu > output.txt 2>&1 &

# More frequent checkpoints (every 5 min) and no pinning (several simulations on the same node)
./run.sh --lang en -cpt 5 -pin off
```

### Script options

| Option | Description |
|---|---|
| `--gmx <name\|path>` | GROMACS executable to use (alternative: `GMX_BIN` variable) |
| `--launcher "<cmd>"` | Prefix used to launch `mdrun` (e.g. `"mpirun -np 4"`) |
| `--top <file>` | Topology to use (default: the only `.top` in `Base/`) |
| `--gro <file>` | Initial coordinates (default: the only `.gro` in `Base/`) |
| `--maxwarn <N>` | Allow up to N `grompp` warnings. Requires `--maxwarn-reason` |
| `--maxwarn-reason "<text>"` | Required reason with `--maxwarn`; it is recorded in the log |
| `--stop-on-error` | Stop the whole queue at the first failure |
| `--extend <folder/SIM>` | Extension mode for a completed simulation (requires `--extend-ps`) |
| `--extend-ps <ps>` | Picoseconds added in extension mode |
| `--allow-risky` | Allow the flags marked with ⚠ (not recommended) |
| `--lang <es\|en>` | Language of the interface and the log (default `es`). Aliases: `--language`, `--idioma`, `--lenguaje`, `--语言` |
| `-h`, `--help` | Show the help (also `--ayuda`, `--帮助`) |
| `--` | End of the script options |

## Interface language (`--lang`)

Every script message (console, progress bar, banners, log and `--help`) is available in **Spanish** and **English**. Spanish is the default.

```bash
./run.sh --lang en                 # English
./run.sh --language english        # the same, written in English
./run.sh --idioma inglés           # the same, written in Spanish
./run.sh --语言 英语                # the same, written in Chinese
GMX_RUNNER_LANG=en ./run.sh        # through an environment variable
```

| Item | Accepted forms |
|---|---|
| Flag name | `--lang`, `--language`, `--idioma`, `--lenguaje`, `--语言`, `--語言` (also with `=`: `--lang=en`) |
| English | `en`, `en_US`, `eng`, `english`, `inglés`, `ingles`, `英语`, `英文` |
| Spanish | `es`, `es_ES`, `esp`, `spa`, `español`, `espanol`, `spanish`, `castellano`, `西班牙语`, `西班牙文` |
| Chinese | `zh`, `chinese`, `chino`, `中文`, `汉语`: the script interface is not available in Chinese yet, so **English** is used with a notice (the documentation is available in [Chinese](README.zh-CN.md)) |

- Values are case-insensitive (`English`, `INGLÉS`).
- The flag is read **before any other option**, so even errors in the other options are shown in the chosen language. It can go in any position before `--`.
- Priority: `--lang` > `GMX_RUNNER_LANG` > Spanish.
- An unrecognized value stops the script with a message in all three languages.
- The output of GROMACS itself is not translated. File names (`simulation_log_...`, `temp-press.xvg`, `Volumen.xvg`...) do not change with the language, so scripts that depend on them keep working.

> Tip: to always use English, add `export GMX_RUNNER_LANG=en` to your `~/.bashrc`.

## Main Functions

### 1. Base file detection

`select_base_file()` looks in `Base/` and requires **exactly one** `.top` and **exactly one** `.gro`. If there are several, the script **aborts and lists the files found** instead of picking the first one returned by `find`. To choose explicitly:

```bash
./run.sh --top Base/system.top --gro Base/system.gro
```

If the `Base` folder, the `.top` or the `.gro` is missing, the script stops with an error. Internally both paths are made **absolute**, so `grompp` receives them correctly even though it runs inside `<folder>/<SIM>/`.

### 2. Logging and banners

- `show_simulation_start_banner()` / `show_simulation_end_banner()`: global banners (the end banner includes the total time). Creates `simulation_log_YYYY.MM.DD_HH.MM.SS.log`.
- `show_individual_simulation_start()` / `show_individual_simulation_end()`: per-simulation banners (type, folder, status and time).
- `log_section_separator()`: section separators in the log.
- `log_message()`: unified logging with the levels `INFO`, `SUCCESS`, `ERROR`, `WARNING` and `PROGRESS`. **Each `WARNING` increments `warning_count`**.
- `log_summary()`: final summary. The status is `✓ Success` if there were no errors or warnings, `✓ Success (warnings: N)` if there were only warnings, and `✗ With errors (N)` if there were errors.

### 3. Progress

- `render_global_bar()`: simulation start line (`Sim N/T running · X/T processed`).
- `report_queue_status()`: queue status after each simulation (console + log).
- `queue_tag()`: the `· Sim N/T` label added to the step bar.
- `format_step_eta()`: the `· ETA ...` label (estimated finish time) added to the step bar.
- `render_step_bar()` / `render_bar()`: step bar drawn with `█` and `░`, fitted to the terminal width.
- `draw_line()`: repaints the current line and handles console resizes.
- `get_mdp_value()`: reads values (`nsteps`, `integrator`) from a `.mdp`.
- `get_current_step_from_log()`: gets the current step from the log.
- `run_mdrun_with_progress()`: runs `mdrun` in the background and keeps the bar alive. If the output is not a terminal, it delegates to `run_mdrun()`.

### 4. MDP file processing

- `parse_mdp_filename()`: `01-150-Base-MIN.mdp` → `01|150|Base|MIN`
- `find_and_sort_mdps()`: finds the `.mdp` files in `MDPs/` and sorts them numerically. The list is read **only once** at start-up to know the total size of the queue.

### 5. Path handling

- `get_coordinate_file_path()`: resolves the input `.gro` (`Base`, another simulation in the same folder, or in another folder such as `150/NVT` from `160`).
- `get_mdp_file_path()`: resolves the path of the `.mdp` inside `MDPs/`.

### 6. Running GROMACS commands

- `execute_gromacs_command()`: runs a command **received as a list of arguments (no `eval`)**, recording a header (with the command escaped by `printf '%q'`), the result and the exit code in the log. `gmx energy` selections are sent through standard input.
- `run_grompp()`: `$GMX_EXE grompp -f ... -c ... -p ... -o ...`, **without `-maxwarn`** unless explicitly authorized (`--maxwarn` + `--maxwarn-reason`). Adds `-t <previous stage>.cpt` when appropriate. If `grompp` fails, `show_grompp_diagnostics()` prints the `WARNING`/`ERROR` blocks found to the console.
- `run_mdrun()`: runs the array built by `build_mdrun_cmd()` (mode without bars)
- `run_energy()`: `$GMX_EXE energy` with the selections through standard input; its exit code is checked.

### 7. Energy extraction by term name

The indices of the `gmx energy` menu change with the force field, the thermostat/barostat and the ensemble, so **the script does not use fixed numbers**. Instead:

1. `probe_energy_terms()` runs `gmx energy` on the `.edr` sending only `0`, which makes GROMACS print the term menu and exit (the test `.xvg` goes to a temporary directory that is deleted).
2. The menu is parsed into an `index|name` table.
3. `find_energy_term_index()` looks for each term by **name**, case-insensitively and without the trailing unit (`Pressure (bar)` is equivalent to `Pressure`). The match is exact, so `Pressure` is not confused with `Pres.-DC-(bar)`.
4. `extract_energy_terms()` builds the selection with the indices found and calls `gmx energy`.

What is extracted depending on the simulation name pattern:

| Pattern | Terms | Generated files |
|---|---|---|
| `MIN*` | `Potential` | `potential.xvg` |
| `NPT*` | `Temperature`, `Pressure` and `Volume` | `temp-press.xvg`, `Volumen.xvg` |
| anything else (`ANE`, `NVT`...) | `Temperature`, `Pressure` | `temp-press.xvg` |

**If a term does not exist in the `.edr`**, the script **does not guess an index**: it records a warning with the missing terms and extracts only the available ones. If none is available, it does not generate that `.xvg` and also records it as a warning.

**Post-processing**: `extract_energy_terms()` returns success only if `gmx energy` finished with exit code `0` **and** the `.xvg` exists and is not empty. A failure is recorded as a post-processing failure (mdrun stays marked as complete and **is not repeated**) and the run ends with exit code `2` if there were no other errors.

> To check which terms the script sees in your system: `echo 0 | gmx energy -f NPT.edr`. The menu lines of the form `11  Potential` are the ones that are parsed.

### 8. Verification, states and resuming

A simulation **is not considered complete just because `.tpr`, `.gro` and `.xvg` files exist**. `classify_md_state()` cross-checks several sources and stores the result in `MD_STATE` / `MD_STATE_REASON`:

| State | Interpretation | Action |
|---|---|---|
| `NOT_STARTED` | There is no `.tpr` | Run from `grompp` |
| `COMPLETED` | The log contains `Finished mdrun`, the **last step in the `.log` reaches the `nsteps` of the `.tpr`** (in minimizations it is enough that `mdrun` finished) and `.gro` and `.edr` exist | Skipped |
| `INTERRUPTED` | Valid progress, but steps are missing (for example, the log has no `Finished mdrun` or it ends before the final step because of a signal) | Resumed with `mdrun -cpi` if there is a `.cpt` |
| `FAILED` | Inconsistency: the `.tpr` does not match the current `.mdp` (different `nsteps`), there are `.gro`/`.edr` files without a `.log`, or the `.gro`/`.edr` is missing although the log shows the end | **Nothing is touched**: it counts as an error and manual review is required |

`nsteps` and the integrator are read from the `.tpr` with `gmx dump -s` (if that is not possible, the `.mdp` is used). In addition, after every `mdrun` with exit code `0`, the script **checks again** that the state is `COMPLETED`: a `0` from `mdrun` without reaching the final step is treated as a failure.

**`check_and_continue_simulation()`** returns four codes:

| Code | Meaning |
|---|---|
| `0` | Ready: it was already complete, or it was resumed successfully (mdrun **and** energies) |
| `1` | Nothing to resume: it runs from the beginning |
| `2` | **Failed**: inconsistent state, or it tried to resume and failed |
| `3` | `mdrun` is complete, but the energy extraction failed (post-processing) |

Behavior per situation:

| Situation | Action |
|---|---|
| `COMPLETED` with energies | Skipped |
| `COMPLETED` but `.xvg` files missing | Only the energies are re-extracted (`mdrun` is not repeated); on failure, code `3` |
| `INTERRUPTED` with `.cpt` | `mdrun -cpi` continues from the checkpoint (with progress bar) |
| `INTERRUPTED` without `.cpt` | Warning and `mdrun` restart |
| `FAILED`, or resuming fails (code `2`) | Counted as an error and **not restarted from `grompp`**: the `.tpr` and the `.cpt` are kept |

If you want to start a failed or inconsistent simulation from scratch, delete its folder manually (for example `rm -r 150/NPT`) and run `./run.sh` again.

#### Three different continuity operations

| What you want to do | How the script does it |
|---|---|
| **Create a new stage** (NVT → NPT) | `grompp -c <ref>.gro -t <ref>.cpt ...` (normal queue workflow) |
| **Recover the same** interrupted stage | `mdrun -cpi <SIM>.cpt` (automatic resuming) |
| **Extend a finished** production run | `gmx convert-tpr -extend` + `mdrun -cpi` (`--extend` mode) |

`-t` in `grompp` **is not equivalent** to `mdrun -cpi`, and `-cpi` is never added to a transition where the ensemble changes.

#### When `grompp -t` is used

Only in a **new** stage whose reference is not `Base`, when **both the reference stage and the new one use a dynamics integrator** (`md`, `md-vv`, `md-vv-avek`, `sd`, `bd`) and `<ref>/<REF>.cpt` exists. It is recorded in the log. It is not used (with an informational message) if either of them is a minimization. If the reference `.cpt` is missing, or the new `.mdp` has `gen-vel = yes` (which regenerates velocities and cancels part of the continuity), a **warning** is recorded. The `.mdp` parameters (`continuation`, `gen-vel`, thermostat, barostat...) must be consistent with the new stage: the script does not modify them.

### 9. Individual simulation

`run_simulation_from_mdp()` orchestrates each new simulation: banner → check of `.gro`, `.top` and `.mdp` → `-t` decision → directory creation → `grompp` → `mdrun` with bar → check that the state is `COMPLETED` → energy extraction → end banner with the time. It returns `0` (all good), `1` (`grompp`/`mdrun` failed) or `3` (`mdrun` fine, `gmx energy` failed). Every path passed to GROMACS is absolute.

### 10. Arguments, GROMACS selection and `mdrun` flags

- Language: `L "español" "English"` returns the text in the active language; `normalize_lang()` / `set_ui_lang()` interpret `--lang` (and its aliases) before any other argument.
- Argument parsing: separates the script options (`--gmx`, `--launcher`, `--allow-risky`, `--lang`, `--help`) from the `mdrun` flags, which are stored in the `MDRUN_USER_ARGS` array.
- `check_user_flags()`: rejects the flags managed by the script (`MANAGED_FLAGS`) and the ones that break the queue (`RISKY_FLAGS`, with the reason in `risky_reason()`).
- `gmx_describe()`: runs `--version` to confirm that an executable is GROMACS and returns version, MPI type, GPU and precision.
- `select_gromacs()`: applies the priority `--gmx` > `GMX_BIN` > `PATH` search, removes duplicates by link and asks if there are several. Sets `GMX_EXE`, `GMX_INFO` and `GMX_MPI_KIND`.
- `validate_mdrun_flags()`: checks the flags with the parser of the chosen GROMACS version (see above).
- `build_mdrun_cmd()`: builds the **global `MDRUN_CMD` array** in this order: launcher (array), executable, script default flags (`-v`, `-pin auto`), `-deffnm`, internal parameters (`-cpi` when resuming) and user flags. There is no `eval`: each array element is a literal argument and it is run with `"${MDRUN_CMD[@]}"`.
- `dependency_check()`: decides whether a stage can be launched based on the state of its reference (see [Dependencies between stages](#dependencies-between-stages)).
- `run_extend_mode()`: implements `--extend` (see [Extension mode](#extension-mode---extend)).

## Dependencies between stages

Each simulation depends on its **reference** (the `reference` field of the `.mdp` name). Before launching it, `dependency_check()` checks that the reference is ready:

| Reference state | Result |
|---|---|
| `Base` | Always available |
| Finished successfully in this run, or was already complete | Continues |
| `mdrun` complete but `gmx energy` failed | Continues (the `.gro` and the `.cpt` are valid) |
| Failed or was blocked | The stage is marked **blocked** and is not run |
| It is in the queue but has not been processed yet | Blocked (check the numbering of the `.mdp` files) |
| It is outside the queue (for example `150/NVT` from `160`) | It must be `COMPLETED` on disk |

```text
01 MIN  -> OK
02 NVT  -> FAILS
03 NPT  -> depends on 02: BLOCKED (not launched)
04 NVT at another temperature, independent -> continues
```

With `--stop-on-error` the simple policy applies: at the first failure the whole queue stops and the remaining simulations are counted as not run.

## Exit codes

| Code | Meaning |
|---|---|
| `0` | All good |
| `1` | A simulation failed, was blocked, or the queue was stopped (`--stop-on-error`) |
| `2` | The simulations finished, but only the post-processing (`gmx energy`) failed |

This way a scheduler, `cron` or another script can tell a global success from a failure. Example: `./run.sh && echo "queue OK"`. The log summary lists errors, post-processing failures and blocked simulations separately.

## Extension mode (`--extend`)

Extends an **already completed** production run without starting an independent trajectory. It is a separate mode: it does not process the queue.

```bash
# Add 15 ns (15000 ps) to an NPT that already completed its steps
./run.sh --lang en --extend 150/NPT --extend-ps 15000 -ntmpi 1 -ntomp 8 -nb gpu
```

What it does, in order:

1. Checks that `150/NPT/NPT.tpr` and `NPT.cpt` exist, that the integrator is a dynamics one and that the simulation is `COMPLETED` (if it is interrupted, resume it with a normal `./run.sh`).
2. Creates timestamped backups: `NPT.pre-extend_<date>.tpr` and `.cpt`.
3. Runs `gmx convert-tpr -s NPT.tpr -extend <ps> -o NPT.extend_tmp.tpr` and replaces `NPT.tpr` **only if it succeeded**.
4. Records the extension in `NPT.extended` (so the normal queue does not mistake the extended `nsteps` for a mismatch with the `.mdp`).
5. Continues with `mdrun -cpi NPT.cpt` (appending to the existing files), checks that the state is `COMPLETED` and extracts the energies again.

`--extend-ps` is in **picoseconds**. The log is saved as `simulation_log_extend_YYYY.MM.DD_HH.MM.SS.log`. The exit codes are `0`, `1` or `2` as above.

## Recommended tests

Before using the script in a campaign, it is worth verifying it in an **isolated test directory** (not in the official CB15 folders) with very short simulations:

| Test | What should happen |
|---|---|
| Name/path with spaces or special characters | Handled as literal data, without `eval` |
| A real `grompp` `WARNING` | The stage stops and the log shows the diagnostics |
| Simulated `mdrun` failure | It is recorded and the global exit code is non-zero |
| Half-finished run with existing files | It is **not** classified as `COMPLETED` |
| NVT → NPT | `grompp` receives `-t` with the previous `.cpt` and the `.mdp` is consistent |
| Interrupt a stage and relaunch | Continues from its `.cpt` without overwriting previous work |
| `gmx energy` failure | Reported as post-processing; `mdrun` is not repeated |
| `--lang en` / `--lang es` | Every message, the log and `--help` appear in the chosen language |

The script logic was checked with a simulated `gmx` (no real computation) for these scenarios; **it still has to be validated with a very short dynamics run on real GROMACS**, in particular the format of `gmx dump` and of the `Step Time` table of the `.log` in your version.

## Execution Flow

1. **Initialization**: reads the language, then the arguments, detects/selects GROMACS and validates the `mdrun` flags; then checks `Base/`, starts the log (which records the GROMACS and the flags used), lists and sorts the `.mdp` files and computes the queue size.
2. **Loop in numerical order**: for each `.mdp` it computes its queue position and decides whether to skip, resume or run.
3. **Each simulation**: dependency check → state classification (`COMPLETED` / `INTERRUPTED` / `FAILED`) → `grompp` (with `-t` when appropriate) → `mdrun` (step bar + queue position + ETA) → final step check → energy extraction by name.
4. **After each simulation**: the queue status is recorded (`Queue: N/T processed`).
5. **Finish**: summary with successful simulations, errors, post-processing failures, blocked simulations and warnings, end banner with the total time and **global exit code** (`0`, `1` or `2`).

## Example Run

### MDP files

1. `01-150-Base-MIN.mdp` – Minimization from the base coordinates
2. `02-150-MIN-ANE.mdp` – Annealing from the minimization
3. `03-150-ANE-NPT.mdp` – NPT equilibration from the annealing
4. `04-150-NPT-NVT.mdp` – NVT production from NPT
5. `05-160-150_NVT-NVT.mdp` – Production in `160` from `150/NVT`

### Run

```bash
chmod +x run.sh
./run.sh --lang en
```

### Expected output (during the 2nd simulation)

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

## Log Files

`simulation_log_YYYY.MM.DD_HH.MM.SS.log` contains banners, executed commands, the full GROMACS output (including that of `mdrun -v`), times, errors, warnings, the queue status after each simulation and the final summary. The script's own messages in the log follow the chosen language.

```bash
tail -f simulation_log_2026.01.15_10.45.00.log
```

## Requirements

- **GROMACS** installed and reachable in the `PATH` (`gmx`, `gmx_mpi`, `gmx-2025`, ...) or given with `--gmx`. If you load it with `GMXRC`, do so before running the script
- **Bash 4.3** or later (`mapfile` and negative array indices)
- `awk`, `find`, `sed`, `grep`, `tail`, `sort`, `cp`, `mv`, `tput`, `mktemp`, `timeout`, `readlink` and GNU `date` (`date -d`, used by the ETA), available by default on WSL2/Ubuntu
- GROMACS tools used in addition to `grompp`, `mdrun` and `energy`: `gmx dump` (reads `nsteps` and the integrator from the `.tpr`) and `gmx convert-tpr` (only in `--extend`)
- Only for MPI builds with several ranks: `mpirun` (or your cluster launcher) and `--launcher`

## Usage

```bash
chmod +x run.sh

# Basic, in English (asks which GROMACS to use if there are several)
./run.sh --lang en

# With mdrun flags
./run.sh --lang en -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v

# Unattended run (no bars; progress goes to the log).
# Without a terminal it cannot ask, so with several GROMACS --gmx is required
nohup ./run.sh --lang en --gmx gmx -ntomp 8 -nb gpu > output.txt 2>&1 &
tail -f simulation_log_*.log

# Choose topology/coordinates explicitly (if Base/ has more than one .top or .gro)
./run.sh --lang en --top Base/system.top --gro Base/system.gro

# Accept a specific grompp warning (recorded with its reason)
./run.sh --lang en --maxwarn 1 --maxwarn-reason "Non-zero net charge reviewed and accepted"

# Stop the whole queue at the first failure
./run.sh --lang en --stop-on-error

# Extend a completed simulation by 15 ns
./run.sh --lang en --extend 150/NPT --extend-ps 15000 -ntmpi 1 -ntomp 8 -nb gpu

# Spanish interface (default)
./run.sh
```

Full help: `./run.sh --lang en --help`

## Changelog

### Latest version (ETA and languages)

- **ETA**: the step bar shows the estimated finish time of the running simulation (`ETA Wed 02 Dec · 14:30:12`, with `(+Nd)` if it finishes on another day).
- **Log name**: `simulation_log_YYYY.MM.DD_HH.MM.SS.log` (and `simulation_log_extend_YYYY.MM.DD_HH.MM.SS.log`), easier to read.
- **Languages**: `--lang es|en` (with aliases and values in Spanish, English and Chinese) and the `GMX_RUNNER_LANG` variable. README in English, Spanish and Chinese.

### Fixes from the technical review

**Critical** priority
- **`-maxwarn 1` removed by default**: `grompp` stops on any `WARNING` and shows the diagnostics. Accepting warnings requires `--maxwarn N --maxwarn-reason "..."` and is recorded.
- **Completed simulation detection**: the file-existence check was replaced by a `COMPLETED` / `INTERRUPTED` / `FAILED` classification based on the `.tpr`, the last step of the `.log`, `Finished mdrun` and consistency with the `.mdp`.
- **NVT → NPT continuity**: new stages chained from a dynamics run use `grompp -t <previous stage>.cpt` when appropriate.

**High** priority
- **`eval` removed**: commands and `--launcher` as Bash arrays.
- **Global exit code**: `1` if there were errors or blocked stages, `2` if only the post-processing failed.
- **Dependencies**: a failed stage blocks the ones that depend on it; `--stop-on-error` stops the whole queue.

**Medium / simple / future** priority
- **`-pin o` → `-pin auto`** by default; `-pin` requires a full value (`auto`, `on`, `off`).
- **`Base/` selection**: exactly one `.top` and one `.gro`, or `--top` / `--gro`.
- **`gmx energy`**: its exit code is checked and a failure is treated as post-processing, without repeating `mdrun`.
- **`--extend` mode** with `gmx convert-tpr -extend`, separate from "new stage" and "resume".

Behavior changes to keep in mind
- A simulation whose `.tpr` does not match the current `.mdp` (different `nsteps`) is now marked `FAILED` instead of being skipped as complete.
- The paths passed to GROMACS are absolute.
- The first `.top`/`.gro` is no longer silently picked if there are several.

### Previous version (configurable GROMACS)

- **GROMACS detection and selection**: `gmx` is no longer assumed. Every `gmx*` in the `PATH` is found and verified with `--version` and, if there are several, the user is asked which one to use (or it is given with `--gmx` / `GMX_BIN`). The chosen executable is used in `grompp`, `mdrun` and `energy`.
- **`mdrun` flags from the command line**: any single-dash flag is passed to `mdrun` in every simulation, including resuming from a checkpoint. The default values (`-v -pin o` in that version; now `-v -pin auto`) only apply if the user does not set them.
- **Flag validation** with GROMACS itself before launching the queue, and rejection of the flags the script manages (`-s`, `-deffnm`, `-cpi`, ...) or that would break the workflow (`-maxh`, `-nsteps`, `-noappend`, multi-simulation). `--allow-risky` allows the latter.
- **Support for MPI builds** with `--launcher "mpirun -np N"` and warnings when the flags do not match the build type.
- **Built-in help** with `--help`.
- The log records the chosen GROMACS, its version and the flags used.

### Earlier version

- **Global queue**: the percentage is now reported after each simulation (`Queue: N/T processed`), with success and error counters. The step bar includes `· Sim N/T`, and the start line makes clear that it counts already processed simulations.
- **Warnings**: `warning_count` is incremented on every `log_message "WARNING"`, so the final summary no longer always shows 0.
- **Resuming**: if it fails, it is no longer restarted from `grompp`; it counts as an error and the `.tpr` and `.cpt` are kept.
- **Energies**: terms are looked up by name in the `.edr` instead of using fixed indices (10, 15, 17, 22).
- **Summary**: the end banner shows `✓ Success (warnings: N)` when there were warnings but no errors.

This system makes it possible to organize and run complex simulation protocols in a reproducible, automated way, with visual progress tracking and verification of the state of each step.
