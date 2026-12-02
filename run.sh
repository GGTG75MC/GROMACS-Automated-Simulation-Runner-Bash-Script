#!/bin/bash

# ==========================================
#       ARGUMENTOS DE LÍNEA DE COMANDOS
# ==========================================
# Uso:  ./run.sh [opciones del script] [flags de mdrun ...]
#
# Todo lo que NO sea una opción del script (--gmx, --launcher, ...) se pasa
# tal cual a "gmx mdrun" en TODAS las simulaciones de la cola.
# El script ya gestiona por su cuenta -s, -deffnm, -cpi y los nombres de salida.
#
# Códigos de salida:
#   0 = todo correcto
#   1 = alguna simulación falló o quedó bloqueada por una dependencia
#   2 = las simulaciones terminaron, pero falló el posprocesamiento (gmx energy)

GMX_REQUESTED="${GMX_BIN:-}"   # --gmx o variable de entorno GMX_BIN
MDRUN_LAUNCHER=""              # --launcher "mpirun -np 4"
ALLOW_RISKY=false              # --allow-risky
MDRUN_USER_ARGS=()             # flags de mdrun escritos por el usuario
USER_TOP=""                    # --top  (por defecto: único .top de Base/)
USER_GRO=""                    # --gro  (por defecto: único .gro de Base/)
MAXWARN=""                     # --maxwarn N (requiere --maxwarn-reason)
MAXWARN_REASON=""              # motivo que se registra en el log
STOP_ON_ERROR=false            # --stop-on-error
EXTEND_TARGET=""               # --extend <carpeta/SIM>
EXTEND_PS=""                   # --extend-ps <picosegundos>

# ==========================================
#       IDIOMA / LANGUAGE / 语言  (--lang es|en)
# ==========================================
# Español por defecto. Se cambia con --lang (o sus alias) o con la variable de
# entorno GMX_RUNNER_LANG; la flag tiene prioridad sobre la variable.
UI_LANG="es"

# Devuelve el texto en el idioma activo:  L "texto en español" "text in English"
L() {
    if [ "$UI_LANG" = "en" ]; then
        printf '%s' "$2"
    else
        printf '%s' "$1"
    fi
}

# Normaliza un idioma escrito en español, inglés o chino -> es | en | zh
normalize_lang() {
    local v="${1,,}"
    v="${v//_/-}"
    case "$v" in
        es|es-*|esp|spa|espa*ol|spanish|castellano|西班牙语|西班牙語|西班牙文|西语)
            echo es ;;
        en|en-*|eng|english|ingl*s|英语|英語|英文)
            echo en ;;
        zh|zh-*|chi|zho|chinese|chino|中文|汉语|漢語|简体中文|繁體中文)
            echo zh ;;
        *)
            return 1 ;;
    esac
}

set_ui_lang() {
    local norm
    if ! norm=$(normalize_lang "$1"); then
        echo "ERROR: idioma no reconocido / unknown language / 未知语言: '$1'  (es | en)" >&2
        exit 1
    fi
    if [ "$norm" = "zh" ]; then
        # La interfaz del script existe en español e inglés; el README también en chino
        echo "Nota: la interfaz en chino no está disponible; se usa inglés. | Note: Chinese UI is not available; using English. | 提示：脚本界面暂无中文版，将使用英文（中文文档见 README.zh-CN.md）。" >&2
        norm="en"
    fi
    UI_LANG="$norm"
}

# Variable de entorno (la flag, leída justo después, tiene prioridad)
if [ -n "${GMX_RUNNER_LANG:-}" ]; then
    set_ui_lang "$GMX_RUNNER_LANG"
fi

# Lectura previa de la flag de idioma, ANTES de cualquier otro mensaje, para que
# también los errores de las demás opciones salgan en el idioma elegido.
_lang_args=("$@")
for (( _li = 0; _li < ${#_lang_args[@]}; _li++ )); do
    case "${_lang_args[$_li]}" in
        --)
            break ;;
        --lang|--language|--idioma|--lenguaje|--语言|--語言)
            if (( _li + 1 >= ${#_lang_args[@]} )); then
                echo "ERROR: ${_lang_args[$_li]} requiere un valor / requires a value / 需要一个值  (es | en)" >&2
                exit 1
            fi
            set_ui_lang "${_lang_args[$((_li + 1))]}"
            _li=$((_li + 1)) ;;
        --lang=*|--language=*|--idioma=*|--lenguaje=*|--语言=*|--語言=*)
            set_ui_lang "${_lang_args[$_li]#*=}" ;;
        --gmx|--launcher|--top|--gro|--maxwarn|--maxwarn-reason|--extend|--extend-ps)
            _li=$((_li + 1)) ;;   # su valor no se interpreta como flag
    esac
done
unset _lang_args _li

cli_error() {
    echo "ERROR: $*" >&2
    exit 1
}

cli_warn() {
    echo "$(L "ADVERTENCIA: $*" "WARNING: $*")" >&2
}

show_usage() {
    if [ "$UI_LANG" = "en" ]; then
        cat <<'END_OF_USAGE_EN'
GROMACS Automated Simulation Runner

USAGE
  ./run.sh [script options] [mdrun flags]
  ./run.sh --extend <folder/SIM> --extend-ps <ps> [mdrun flags]

SCRIPT OPTIONS (double dash)
  --gmx <name|path>     GROMACS executable to use (e.g. gmx_mpi, /opt/gromacs/bin/gmx).
                        Can also be set with the GMX_BIN environment variable.
                        If omitted and there is more than one in the PATH, you are asked.
  --launcher "<cmd>"    Prefix used to launch mdrun (e.g. "mpirun -np 4"). MPI builds only.
                        Split on spaces (quotes and shell characters are not
                        interpreted); for anything more complex, use a wrapper script.
  --top <file>          Topology to use. Default: the only .top in Base/.
  --gro <file>          Initial coordinates. Default: the only .gro in Base/.
  --maxwarn <N>         Allow up to N grompp warnings. By default grompp stops on
                        any WARNING. Requires --maxwarn-reason.
  --maxwarn-reason "<text>"
                        Reason (required with --maxwarn); it is recorded in the log.
  --stop-on-error       Stop the whole queue at the first failure. Without it, only
                        the stages that depend on the failed one are blocked.
  --extend <folder/SIM> Extension mode: extends an ALREADY COMPLETED simulation
                        (uses gmx convert-tpr -extend and continues from its checkpoint).
  --extend-ps <ps>      Picoseconds to add (with --extend).
  --allow-risky         Allow flags that can break the queue workflow
                        (-maxh, -nsteps, -noappend, ...). Not recommended.
  --lang <es|en>        Language of the interface and the log (default: es).
                        Aliases: --language, --idioma, --lenguaje, --语言. The value
                        can also be written as english, spanish, español, inglés,
                        英语, 西班牙语... Environment variable: GMX_RUNNER_LANG.
  -h, --help            Show this help (also --ayuda, --帮助).
  --                    End of script options; everything after goes to mdrun.

MDRUN FLAGS (single dash; passed as is)
  Threads / ranks  -nt  -ntmpi  -ntomp  -ntomp_pme  -npme
  Affinity         -pin <auto|on|off>  -pinoffset  -pinstride
  GPU              -nb <auto|cpu|gpu>  -pme <auto|cpu|gpu>  -pmefft  -bonded  -update
                   -gpu_id  -gputasks
  Domains (DD)     -dd  -ddorder  -dlb <auto|no|yes>  -dds  -rdd  -rcon  -[no]ddcheck
  Performance      -nstlist  -[no]tunepme  -[no]reprod
  Output/control   -v | -nov  -pforce  -cpt <min>  -[no]cpnum  -xvg  -stepout
  (the full list with descriptions is in the README; for the version
   you have installed:  gmx mdrun -h)

BY DEFAULT the script uses  -v -pin auto  (unless you set them). -pin requires a
full value (auto, on or off); abbreviations such as "o" are ambiguous and rejected.

MANAGED BY THE SCRIPT (rejected if passed)
  -s  -deffnm  -cpi  -cpo  -o  -x  -c  -e  -g

EXIT CODES
  0 all good · 1 a simulation failed or was blocked · 2 only gmx energy failed

EXAMPLES
  ./run.sh --lang en
  ./run.sh --lang en -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v
  ./run.sh --lang en --gmx gmx_mpi --launcher "mpirun -np 4" -ntomp 2
  ./run.sh --lang en --top Base/system.top --gro Base/system.gro
  ./run.sh --lang en --maxwarn 1 --maxwarn-reason "Non-zero net charge accepted, reviewed by EDU"
  ./run.sh --lang en --extend 150/NPT --extend-ps 15000 -ntmpi 1 -ntomp 8 -nb gpu
  GMX_RUNNER_LANG=en nohup ./run.sh --gmx gmx -ntmpi 1 -ntomp 8 -nb gpu -pme gpu > output.txt 2>&1 &
END_OF_USAGE_EN
    else
        cat <<'END_OF_USAGE_ES'
GROMACS Automated Simulation Runner

USO
  ./run.sh [opciones del script] [flags de mdrun]
  ./run.sh --extend <carpeta/SIM> --extend-ps <ps> [flags de mdrun]

OPCIONES DEL SCRIPT (doble guion)
  --gmx <nombre|ruta>   Ejecutable de GROMACS a usar (ej: gmx_mpi, /opt/gromacs/bin/gmx).
                        También se puede fijar con la variable de entorno GMX_BIN.
                        Si no se indica y hay más de uno en el PATH, se pregunta cuál.
  --launcher "<cmd>"    Prefijo para lanzar mdrun (ej: "mpirun -np 4"). Solo para builds MPI.
                        Se separa por espacios (sin interpretar comillas ni caracteres
                        de shell); si necesitas algo más complejo, usa un script envoltorio.
  --top <archivo>       Topología a usar. Por defecto: el único .top de Base/.
  --gro <archivo>       Coordenadas iniciales. Por defecto: el único .gro de Base/.
  --maxwarn <N>         Permite hasta N advertencias de grompp. Por defecto grompp se
                        detiene ante cualquier WARNING. Exige --maxwarn-reason.
  --maxwarn-reason "<texto>"
                        Motivo (obligatorio con --maxwarn); queda registrado en el log.
  --stop-on-error       Detiene toda la cola ante el primer fallo. Sin esta opción solo
                        se bloquean las etapas que dependen de la que falló.
  --extend <carpeta/SIM>  Modo extensión: amplía una simulación YA COMPLETADA
                        (usa gmx convert-tpr -extend y continúa desde su checkpoint).
  --extend-ps <ps>      Picosegundos que se añaden (con --extend).
  --allow-risky         Permite flags que pueden romper el flujo de la cola
                        (-maxh, -nsteps, -noappend, ...). No recomendado.
  --lang <es|en>        Idioma de la interfaz y del log (por defecto: es).
                        Alias: --idioma, --language, --lenguaje, --语言. El valor
                        también puede escribirse como español, inglés, english,
                        spanish, 英语, 西班牙语... Variable de entorno: GMX_RUNNER_LANG.
  -h, --help            Muestra esta ayuda (también --ayuda, --帮助).
  --                    Fin de opciones del script; lo que sigue va a mdrun.

FLAGS DE MDRUN (un guion; se pasan tal cual)
  Hilos / ranks    -nt  -ntmpi  -ntomp  -ntomp_pme  -npme
  Afinidad         -pin <auto|on|off>  -pinoffset  -pinstride
  GPU              -nb <auto|cpu|gpu>  -pme <auto|cpu|gpu>  -pmefft  -bonded  -update
                   -gpu_id  -gputasks
  Dominios (DD)    -dd  -ddorder  -dlb <auto|no|yes>  -dds  -rdd  -rcon  -[no]ddcheck
  Rendimiento      -nstlist  -[no]tunepme  -[no]reprod
  Salida/control   -v | -nov  -pforce  -cpt <min>  -[no]cpnum  -xvg  -stepout
  (la lista completa y su descripción está en el README; para la versión
   que tengas instalada:  gmx mdrun -h)

POR DEFECTO el script usa  -v -pin auto  (si no los fijas tú). -pin exige un valor
completo (auto, on u off); abreviaturas como "o" son ambiguas y se rechazan.

GESTIONADOS POR EL SCRIPT (rechazados si se pasan)
  -s  -deffnm  -cpi  -cpo  -o  -x  -c  -e  -g

CÓDIGOS DE SALIDA
  0 todo correcto · 1 simulación fallida o bloqueada · 2 falló solo gmx energy

EJEMPLOS
  ./run.sh
  ./run.sh --lang en
  ./run.sh -ntmpi 1 -ntomp 8 -nb gpu -pme gpu -pin on -v
  ./run.sh --gmx gmx_mpi --launcher "mpirun -np 4" -ntomp 2
  ./run.sh --top Base/sistema.top --gro Base/sistema.gro
  ./run.sh --maxwarn 1 --maxwarn-reason "Carga neta no nula aceptada, revisada por EDU"
  ./run.sh --extend 150/NPT --extend-ps 15000 -ntmpi 1 -ntomp 8 -nb gpu
  nohup ./run.sh --gmx gmx -ntmpi 1 -ntomp 8 -nb gpu -pme gpu > salida.txt 2>&1 &
END_OF_USAGE_ES
    fi
}

# Asigna el valor de una opción del script (con valor) ya validada su presencia
set_script_option() {
    case "$1" in
        --gmx)             GMX_REQUESTED="$2" ;;
        --launcher)        MDRUN_LAUNCHER="$2" ;;
        --top)             USER_TOP="$2" ;;
        --gro)             USER_GRO="$2" ;;
        --maxwarn)         MAXWARN="$2" ;;
        --maxwarn-reason)  MAXWARN_REASON="$2" ;;
        --extend)          EXTEND_TARGET="$2" ;;
        --extend-ps)       EXTEND_PS="$2" ;;
    esac
}

# ---- Lectura de argumentos ----
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help|--ayuda|--帮助|--幫助)
            show_usage
            exit 0
            ;;
        --lang|--language|--idioma|--lenguaje|--语言|--語言)
            shift 2
            ;;
        --lang=*|--language=*|--idioma=*|--lenguaje=*|--语言=*|--語言=*)
            shift
            ;;
        --gmx|--launcher|--top|--gro|--maxwarn|--maxwarn-reason|--extend|--extend-ps)
            [ $# -ge 2 ] || cli_error "$(L "$1 requiere un valor (usa --help)" "$1 requires a value (see --help)")"
            set_script_option "$1" "$2"
            shift 2
            ;;
        --gmx=*|--launcher=*|--top=*|--gro=*|--maxwarn=*|--maxwarn-reason=*|--extend=*|--extend-ps=*)
            set_script_option "${1%%=*}" "${1#*=}"
            shift
            ;;
        --allow-risky)
            ALLOW_RISKY=true
            shift
            ;;
        --stop-on-error)
            STOP_ON_ERROR=true
            shift
            ;;
        --)
            shift
            MDRUN_USER_ARGS+=("$@")
            break
            ;;
        --*)
            cli_error "$(L "Opción desconocida del script: $1 (usa --help). Los flags de mdrun llevan un solo guion." "Unknown script option: $1 (see --help). mdrun flags use a single dash.")"
            ;;
        *)
            MDRUN_USER_ARGS+=("$1")
            shift
            ;;
    esac
done

# ---- Validación de las opciones del propio script ----
if [ -n "$MAXWARN" ]; then
    [[ "$MAXWARN" =~ ^[1-9][0-9]*$ ]] || cli_error "$(L "--maxwarn requiere un entero positivo (recibido: '$MAXWARN')" "--maxwarn requires a positive integer (got: '$MAXWARN')")"
    [ -n "$MAXWARN_REASON" ] || cli_error "$(L "--maxwarn requiere --maxwarn-reason \"<motivo>\": hay que dejar constancia de por qué se aceptan advertencias de grompp" "--maxwarn requires --maxwarn-reason \"<reason>\": you must record why grompp warnings are accepted")"
elif [ -n "$MAXWARN_REASON" ]; then
    cli_warn "$(L "--maxwarn-reason sin --maxwarn: se ignora (grompp se detiene ante cualquier WARNING)." "--maxwarn-reason without --maxwarn: ignored (grompp stops on any WARNING).")"
fi

if [ -n "$EXTEND_TARGET" ] || [ -n "$EXTEND_PS" ]; then
    [ -n "$EXTEND_TARGET" ] && [ -n "$EXTEND_PS" ] \
        || cli_error "$(L "--extend y --extend-ps deben usarse juntos" "--extend and --extend-ps must be used together")"
    [[ "$EXTEND_PS" =~ ^[0-9]+(\.[0-9]+)?$ ]] && [ "${EXTEND_PS%%.*}" -gt 0 ] 2>/dev/null \
        || cli_error "$(L "--extend-ps requiere un número positivo de picosegundos (recibido: '$EXTEND_PS')" "--extend-ps requires a positive number of picoseconds (got: '$EXTEND_PS')")"
fi

# ---- Flags que el script no permite pasar a mdrun ----
# Gestionados por el script: rutas y nombres de archivos de cada simulación
MANAGED_FLAGS=(s deffnm cpi cpo o x c e g)
# Rompen la lógica de cola/reanudación (ver motivo en risky_reason)
RISKY_FLAGS=(maxh nsteps rerun noappend multidir replex nex reseed)

risky_reason() {
    case "$1" in
        maxh)      echo "$(L "mdrun termina antes de tiempo con código 0 y el script lo daría por completado (la siguiente etapa usaría un .gro a medias)" "mdrun stops early with exit code 0 and the script would treat it as completed (the next stage would use a half-finished .gro)")" ;;
        nsteps)    echo "$(L "sobrescribe el nsteps del .mdp: la barra de progreso y el control de completitud dejan de ser fiables" "overrides the nsteps of the .mdp: the progress bar and the completeness check become unreliable")" ;;
        rerun)     echo "$(L "no ejecuta dinámica, solo recalcula energías de una trayectoria" "does not run dynamics, it only recomputes the energies of a trajectory")" ;;
        noappend)  echo "$(L "separa la salida en archivos .partNNNN y rompe la reanudación y la detección de simulaciones completas" "splits the output into .partNNNN files and breaks resuming and the detection of completed simulations")" ;;
        *)         echo "$(L "multi-simulación / replica exchange: el flujo en cola no lo soporta" "multi-simulation / replica exchange: the queue workflow does not support it")" ;;
    esac
}

check_user_flags() {
    local i tok name m next
    for (( i = 0; i < ${#MDRUN_USER_ARGS[@]}; i++ )); do
        tok="${MDRUN_USER_ARGS[$i]}"
        # Un flag empieza con "-" + letra (así "-1" o "0,1" se tratan como valores)
        [[ "$tok" =~ ^-[A-Za-z] ]] || continue
        name="${tok#-}"

        # -pin exige un valor completo: "o" es ambiguo entre "on" y "off"
        if [ "$name" = "pin" ]; then
            next="${MDRUN_USER_ARGS[$((i + 1))]:-}"
            case "$next" in
                auto|on|off) ;;
                *) cli_error "$(L "-pin requiere un valor completo (auto, on u off); '${next:-<vacío>}' es ambiguo o no válido." "-pin requires a full value (auto, on or off); '${next:-<empty>}' is ambiguous or invalid.")" ;;
            esac
        fi

        for m in "${MANAGED_FLAGS[@]}"; do
            if [ "$name" = "$m" ]; then
                cli_error "$(L "El flag '-$m' lo gestiona el script (archivos de cada simulación) y no puede pasarse a mdrun." "The '-$m' flag is managed by the script (per-simulation files) and cannot be passed to mdrun.")"
            fi
        done

        for m in "${RISKY_FLAGS[@]}"; do
            if [ "$name" = "$m" ]; then
                if $ALLOW_RISKY; then
                    cli_warn "$(L "-$m permitido con --allow-risky: $(risky_reason "$m")." "-$m allowed with --allow-risky: $(risky_reason "$m").")"
                else
                    cli_error "$(L "El flag '-$m' no está permitido: $(risky_reason "$m"). Si sabes lo que haces, usa --allow-risky." "The '-$m' flag is not allowed: $(risky_reason "$m"). If you know what you are doing, use --allow-risky.")"
                fi
            fi
        done
    done
}

check_user_flags

# El lanzador se guarda como ARRAY de argumentos (nunca como texto a reinterpretar)
MDRUN_LAUNCHER_ARR=()
if [ -n "$MDRUN_LAUNCHER" ]; then
    read -r -a MDRUN_LAUNCHER_ARR <<< "$MDRUN_LAUNCHER"
    [ "${#MDRUN_LAUNCHER_ARR[@]}" -gt 0 ] || cli_error "$(L "--launcher está vacío" "--launcher is empty")"
    command -v "${MDRUN_LAUNCHER_ARR[0]}" >/dev/null 2>&1 \
        || cli_error "$(L "El launcher '${MDRUN_LAUNCHER_ARR[0]}' no existe en el PATH" "The launcher '${MDRUN_LAUNCHER_ARR[0]}' is not in the PATH")"
fi

# ==========================================
#       DETECCIÓN Y SELECCIÓN DE GROMACS
# ==========================================
GMX_EXE=""        # ejecutable elegido (ruta absoluta)
GMX_INFO=""       # descripción legible de la versión
GMX_MPI_KIND=""   # "MPI" (MPI real), "thread_mpi" o similar

# Extrae el valor de una clave de la salida de "gmx --version"
#   $1 = clave (ej: "GROMACS version"), $2 = texto
gmx_field() {
    awk -v k="$1" '
        index($0, k ":") == 1 {
            v = substr($0, length(k) + 2)
            gsub(/^[ \t]+|[ \t]+$/, "", v)
            print v; exit
        }' <<< "$2"
}

# Comprueba que $1 es realmente GROMACS y devuelve "version|mpi|gpu|precision".
# Falla (código 1) si no lo es: así se descartan archivos "gmx*" ajenos.
gmx_describe() {
    local exe="$1" out ver mpi gpu prec
    out=$(timeout 20 "$exe" --version 2>&1 < /dev/null) || return 1
    ver=$(gmx_field "GROMACS version" "$out")
    [ -n "$ver" ] || return 1
    mpi=$(gmx_field "MPI library" "$out");   : "${mpi:=?}"
    gpu=$(gmx_field "GPU support" "$out");   : "${gpu:=?}"
    prec=$(gmx_field "Precision" "$out");    : "${prec:=?}"
    printf '%s|%s|%s|%s' "$ver" "$mpi" "$gpu" "$prec"
}

# Hace absoluta una ruta (el script hace "cd" a subcarpetas)
gmx_abs_path() {
    case "$1" in
        /*) printf '%s' "$1" ;;
        *)  printf '%s/%s' "$(cd "$(dirname "$1")" && pwd)" "$(basename "$1")" ;;
    esac
}

# Fija GMX_EXE / GMX_INFO / GMX_MPI_KIND a partir de una ruta y su descripción
gmx_set_selected() {
    local exe="$1" desc="$2" ver mpi gpu prec
    IFS='|' read -r ver mpi gpu prec <<< "$desc"
    GMX_EXE="$exe"
    GMX_MPI_KIND="$mpi"
    GMX_INFO="$(L "GROMACS $ver · MPI: $mpi · GPU: $gpu · precisión: $prec" "GROMACS $ver · MPI: $mpi · GPU: $gpu · precision: $prec")"
}

select_gromacs() {
    local desc exe

    # 1) Elección explícita: --gmx o GMX_BIN
    if [ -n "$GMX_REQUESTED" ]; then
        exe=$(command -v -- "$GMX_REQUESTED" 2>/dev/null) \
            || cli_error "$(L "No se encuentra el ejecutable de GROMACS '$GMX_REQUESTED'" "GROMACS executable '$GMX_REQUESTED' not found")"
        exe=$(gmx_abs_path "$exe")
        desc=$(gmx_describe "$exe") \
            || cli_error "$(L "'$exe' no responde como GROMACS (falló '--version')" "'$exe' does not behave like GROMACS ('--version' failed)")"
        gmx_set_selected "$exe" "$desc"
        return 0
    fi

    # 2) Búsqueda automática: todo ejecutable "gmx*" del PATH que sea GROMACS
    local -a cand_paths=() cand_descs=()
    local -A seen=()
    local -a path_dirs=()
    local dir f real
    IFS=: read -ra path_dirs <<< "$PATH"
    for dir in "${path_dirs[@]}"; do
        [ -n "$dir" ] && [ -d "$dir" ] || continue
        for f in "$dir"/gmx*; do
            [ -f "$f" ] && [ -x "$f" ] || continue
            real=$(readlink -f "$f" 2>/dev/null || echo "$f")
            [ -n "${seen[$real]:-}" ] && continue       # mismo binario por otro enlace (/bin -> /usr/bin)
            desc=$(gmx_describe "$f") || continue
            seen[$real]=1
            cand_paths+=("$f")
            cand_descs+=("$desc")
        done
    done

    local n=${#cand_paths[@]}
    if [ "$n" -eq 0 ]; then
        cli_error "$(L "No se encontró ningún GROMACS (gmx*) en el PATH.
       Carga tu instalación (ej: source /usr/local/gromacs/bin/GMXRC) o usa --gmx /ruta/a/gmx" "No GROMACS (gmx*) found in the PATH.
       Load your installation (e.g. source /usr/local/gromacs/bin/GMXRC) or use --gmx /path/to/gmx")"
    fi

    if [ "$n" -eq 1 ]; then
        gmx_set_selected "${cand_paths[0]}" "${cand_descs[0]}"
        return 0
    fi

    # 3) Hay varios: preguntar (solo posible con terminal)
    local i ver mpi gpu prec
    echo "$(L "¿Qué GROMACS quieres usar? (se detectaron $n)" "Which GROMACS do you want to use? ($n found)")"
    echo ""
    for i in "${!cand_paths[@]}"; do
        IFS='|' read -r ver mpi gpu prec <<< "${cand_descs[$i]}"
        printf '  (%d) %s\n' "$((i + 1))" "$(basename "${cand_paths[$i]}")"
        printf '      %s · MPI: %s · GPU: %s · %s\n' "$ver" "$mpi" "$gpu" "$prec"
        printf '      %s\n' "${cand_paths[$i]}"
    done
    echo ""

    if [ ! -t 0 ]; then
        cli_error "$(L "Hay varios GROMACS y no hay terminal para preguntar. Indica uno con --gmx <nombre|ruta> (o GMX_BIN)." "Several GROMACS installations were found and there is no terminal to ask. Choose one with --gmx <name|path> (or GMX_BIN).")"
    fi

    local choice
    while true; do
        read -r -p "$(L "Selecciona [1-$n]: " "Select [1-$n]: ")" choice || cli_error "$(L "Selección cancelada" "Selection cancelled")"
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "$n" ]; then
            gmx_set_selected "${cand_paths[$((choice - 1))]}" "${cand_descs[$((choice - 1))]}"
            echo ""
            return 0
        fi
        echo "$(L "Opción no válida." "Invalid option.")"
    done
}

select_gromacs
echo "$(L "GROMACS seleccionado: $GMX_EXE" "Selected GROMACS: $GMX_EXE")"
echo "  $GMX_INFO"
echo ""

# ---- Validación de los flags contra ESTA versión de GROMACS ----
# Se lanza "mdrun <flags> -s <inexistente>" en un directorio temporal: el
# parser de GROMACS rechaza flags desconocidos o con valores inválidos antes
# de buscar el .tpr, así se detectan los errores de inmediato y no horas después.
# (Usar el propio GROMACS también cubre flags ocultos y los que cambian entre versiones.)
validate_mdrun_flags() {
    [ "${#MDRUN_USER_ARGS[@]}" -gt 0 ] || return 0
    local tmp out bad
    tmp=$(mktemp -d)
    out=$(cd "$tmp" && timeout 60 "$GMX_EXE" mdrun "${MDRUN_USER_ARGS[@]}" -s "$tmp/__probe__.tpr" 2>&1 < /dev/null)
    rm -rf "$tmp"

    bad=$(awk -v t_unk="$(L "flag desconocido" "unknown flag")" -v t_inv="$(L "valor inválido para" "invalid value for")" '
        /Unknown command-line option/ { print "  " t_unk ": " $NF; next }
        /^  In command-line option /   { opt = $NF; next }
        /Invalid value:/ && opt != ""  { print "  " t_inv " " opt ": " $NF }
    ' <<< "$out")

    if [ -n "$bad" ]; then
        echo "$(L "ERROR: GROMACS rechaza los flags de mdrun indicados:" "ERROR: GROMACS rejects the given mdrun flags:")" >&2
        echo "$bad" >&2
        echo "$(L "Flags válidos para esta versión: $GMX_EXE mdrun -h" "Valid flags for this version: $GMX_EXE mdrun -h")" >&2
        exit 1
    fi
}

validate_mdrun_flags

# ---- Construcción de la línea de mdrun ----
user_has_flag() {
    local a
    for a in "${MDRUN_USER_ARGS[@]}"; do
        [ "$a" = "-$1" ] && return 0
    done
    return 1
}

# Valores por defecto del script (ARRAY), salvo que el usuario los fije
MDRUN_DEFAULT_ARGS=()
if ! user_has_flag v && ! user_has_flag nov; then
    MDRUN_DEFAULT_ARGS+=(-v)
fi
if user_has_flag nov; then
    cli_warn "$(L "Con -nov la barra de progreso solo se actualiza con el .log de GROMACS (cada nstlog pasos)." "With -nov the progress bar is only updated from the GROMACS .log (every nstlog steps).")"
fi
if ! user_has_flag pin; then
    MDRUN_DEFAULT_ARGS+=(-pin auto)
fi

# Avisos según el tipo de build
if [ "$GMX_MPI_KIND" = "MPI" ]; then
    if user_has_flag ntmpi || user_has_flag nt; then
        cli_warn "$(L "Este GROMACS usa MPI real: -ntmpi / -nt no se aplican; usa --launcher \"mpirun -np N\" para fijar los ranks." "This GROMACS uses real MPI: -ntmpi / -nt do not apply; use --launcher \"mpirun -np N\" to set the ranks.")"
    fi
    if [ "${#MDRUN_LAUNCHER_ARR[@]}" -eq 0 ]; then
        echo "$(L "Nota: build MPI sin --launcher; mdrun se ejecutará con 1 rank. Para más: --launcher \"mpirun -np N\"" "Note: MPI build without --launcher; mdrun will run with 1 rank. For more: --launcher \"mpirun -np N\"")" >&2
    fi
elif [ "${#MDRUN_LAUNCHER_ARR[@]}" -gt 0 ]; then
    cli_warn "$(L "--launcher indicado, pero este GROMACS no es MPI real; el launcher se usará de todos modos." "--launcher given, but this GROMACS is not a real MPI build; the launcher will be used anyway.")"
fi

# Línea de comando de mdrun como ARRAY (sin eval; cada argumento viaja literal).
#   $1 = deffnm, $2... = parámetros internos (ej: -cpi x.cpt)
# El resultado queda en el array global MDRUN_CMD.
MDRUN_CMD=()
build_mdrun_cmd() {
    local deffnm="$1"
    shift
    MDRUN_CMD=()
    if [ "${#MDRUN_LAUNCHER_ARR[@]}" -gt 0 ]; then
        MDRUN_CMD+=("${MDRUN_LAUNCHER_ARR[@]}")
    fi
    MDRUN_CMD+=("$GMX_EXE" mdrun "${MDRUN_DEFAULT_ARGS[@]}" -deffnm "$deffnm" "$@" "${MDRUN_USER_ARGS[@]}")
}

# ==========================================
#       DETECCIÓN AUTOMÁTICA DE ARCHIVOS
# ==========================================

ROOT_DIR="$(pwd)"
base_dir="Base"

# Convierte una ruta relativa a la raíz del proyecto en absoluta
resolve_from_root() {
    case "$1" in
        /*) printf '%s' "$1" ;;
        *)  printf '%s/%s' "$ROOT_DIR" "$1" ;;
    esac
}

# Elige el archivo de Base/ con la extensión $1. Exige que haya EXACTAMENTE uno,
# salvo que el usuario lo indique de forma explícita ($2 = --top / --gro).
select_base_file() {
    local ext="$1" user_val="$2"
    local -a found=()
    local f

    if [ -n "$user_val" ]; then
        if [ ! -f "$user_val" ]; then
            echo "$(L "ERROR: el archivo .$ext indicado no existe: $user_val" "ERROR: the given .$ext file does not exist: $user_val")" >&2
            return 1
        fi
        printf '%s' "$user_val"
        return 0
    fi

    mapfile -t found < <(find "$base_dir" -maxdepth 1 -name "*.$ext" -type f | sort)
    case "${#found[@]}" in
        0)
            echo "$(L "ERROR: No se encontró archivo .$ext en la carpeta '$base_dir'" "ERROR: No .$ext file found in folder '$base_dir'")" >&2
            return 1
            ;;
        1)
            printf '%s' "${found[0]}"
            return 0
            ;;
        *)
            echo "$(L "ERROR: Hay ${#found[@]} archivos .$ext en '$base_dir' y no se elige uno al azar:" "ERROR: There are ${#found[@]} .$ext files in '$base_dir' and none is picked at random:")" >&2
            for f in "${found[@]}"; do
                echo "         $f" >&2
            done
            echo "$(L "       Deja uno solo en '$base_dir' o indica el correcto con --${ext} <archivo>." "       Leave only one in '$base_dir' or choose the right one with --${ext} <file>.")" >&2
            return 1
            ;;
    esac
}

top=""
init_gro=""
if [ -z "$EXTEND_TARGET" ]; then
    # Verificar que la carpeta Base existe (salvo que ambos archivos se den explícitamente)
    if [ ! -d "$base_dir" ] && { [ -z "$USER_TOP" ] || [ -z "$USER_GRO" ]; }; then
        echo "$(L "ERROR: No se encuentra la carpeta '$base_dir'" "ERROR: Folder '$base_dir' not found")" >&2
        exit 1
    fi

    top_file=$(select_base_file top "$USER_TOP") || exit 1
    init_gro_file=$(select_base_file gro "$USER_GRO") || exit 1

    # Mostrar archivos detectados
    echo "$(L "Archivos base seleccionados:" "Selected base files:")"
    echo "  TOP: $top_file"
    echo "  GRO: $init_gro_file"
    echo ""

    # Rutas absolutas: las simulaciones se ejecutan dentro de <carpeta>/<SIM>/
    top=$(resolve_from_root "$top_file")
    init_gro=$(resolve_from_root "$init_gro_file")
fi

# ==========================================
#       FUNCIONES AUXILIARES EXISTENTES
# ==========================================

# Configuración de logging
SIMULATION_START_TIME=""
LOG_FILE=""

# Contadores globales (los usan log_message y el resumen final)
warning_count=0     # se incrementa automáticamente en cada log_message "WARNING"
error_count=0       # simulaciones que fallaron (grompp/mdrun/estado inconsistente)
processed_count=0   # simulaciones correctas (mdrun y posprocesamiento)
postproc_count=0    # mdrun terminó bien, pero falló gmx energy
blocked_count=0     # no ejecutadas por depender de una etapa fallida (o por --stop-on-error)

# Función para mostrar banner de inicio de simulación general
show_simulation_start_banner() {
    SIMULATION_START_TIME=$(date +%s)
    local current_date=$(date '+%Y-%m-%d %H:%M:%S')
    local system_name="GROMACS MD Simulation"

    # Crear nombre del archivo de log
    LOG_FILE="$ROOT_DIR/simulation_log_$(date +%Y.%m.%d_%H.%M.%S).log"

    # Banner para consola
    echo ""
    echo "╔════════════════════════════════════════════╗"
    echo "          $(L "INICIO DE SIMULACIÓN" "SIMULATION START")              "
    echo "╠════════════════════════════════════════════╣"
    echo "  $(L "Fecha" "Date"): $current_date               "
    echo "  $(L "Sistema" "System"): $system_name            "
    echo "$(L "  Archivos base detectados en carpeta 'Base'" "  Base files detected in folder 'Base'")"
    echo "  TOP: $(basename "$top")"
    echo "  GRO: $(basename "$init_gro")"
    echo "╚════════════════════════════════════════════╝"
    echo ""

    # Escribir al archivo de log
    {
        echo "╔════════════════════════════════════════════╗"
        echo "           $(L "INICIO DE SIMULACIÓN" "SIMULATION START")              "
        echo "╠════════════════════════════════════════════╣"
        echo "  $(L "Fecha" "Date"): $current_date               "
        echo "  $(L "Sistema" "System"): $system_name            "
        echo "$(L "  Archivos base: $(basename "$top"), $(basename "$init_gro")" "  Base files: $(basename "$top"), $(basename "$init_gro")")"
        echo "╚════════════════════════════════════════════╝"
        echo ""
    } > "$LOG_FILE"
}

# Función para mostrar banner de final de simulación general
show_simulation_end_banner() {
    local current_date=$(date '+%Y-%m-%d %H:%M:%S')
    local end_time=$(date +%s)
    local execution_time=$((end_time - SIMULATION_START_TIME))
    local hours=$((execution_time / 3600))
    local minutes=$(((execution_time % 3600) / 60))
    local seconds=$((execution_time % 60))
    local formatted_time=$(printf "%02d:%02d:%02d" $hours $minutes $seconds)
    local status="$(L "${1:-Completado}" "${1:-Completed}")"  # Estado por defecto

    # Banner para consola
    echo ""
    echo "╔════════════════════════════════════════════╗"
    echo "           $(L "FINAL DE SIMULACIÓN" "SIMULATION END")               "
    echo "╠════════════════════════════════════════════╣"
    echo "  $(L "Fecha" "Date"): $current_date               "
    echo "  $(L "Estado" "Status"): $status                       "
    echo "  $(L "Tiempo ejecución" "Run time"): $formatted_time                "
    echo "╚════════════════════════════════════════════╝"
    echo ""

    # Escribir al archivo de log
    {
        echo ""
        echo "╔════════════════════════════════════════════╗"
        echo "           $(L "FINAL DE SIMULACIÓN" "SIMULATION END")               "
        echo "╠════════════════════════════════════════════╣"
        echo "  $(L "Fecha" "Date"): $current_date               "
        echo "  $(L "Estado" "Status"): $status                       "
        echo "  $(L "Tiempo ejecución" "Run time"): $formatted_time                "
        echo "╚════════════════════════════════════════════╝"
        echo ""
    } >> "$LOG_FILE"
}

# Función para mostrar banner de inicio de simulación individual
show_individual_simulation_start() {
    local sim_type="$1"      # MIN, ANE, NPT, NVT
    local folder="$2"        # Carpeta actual
    local step="$3"          # Paso de la simulación
    local current_date=$(date '+%Y-%m-%d %H:%M:%S')

    # Mapear códigos a nombres completos
    case $sim_type in
        "MIN") sim_name="$(L "MINIMIZACIÓN" "MINIMIZATION")" ;;
        "ANE") sim_name="ANNEALING" ;;
        "NPT") sim_name="$(L "EQUILIBRIO NPT" "NPT EQUILIBRATION")" ;;
        "NVT") sim_name="$(L "PRODUCCIÓN NVT" "NVT PRODUCTION")" ;;
        *) sim_name="$sim_type" ;;
    esac

    # Banner para consola
    echo ""
    echo "╔════════════════════════════════════════════╗"
    echo "          $(L "INICIO" "START") - $sim_name            "
    echo "╠════════════════════════════════════════════╣"
    echo "  $(L "Fecha" "Date"): $current_date               "
    echo "  $(L "Carpeta" "Folder"): $folder                          "
    echo "  $(L "Simulación" "Simulation"): $sim_type                            "
    echo "╚════════════════════════════════════════════╝"
    # Barra global (justo debajo del mensaje de inicio); la barra de pasos
    # se dibuja en la línea siguiente cuando arranca mdrun
    render_global_bar

    # Escribir al archivo de log
    {
        echo ""
        echo "╔════════════════════════════════════════════╗"
        echo "          $(L "INICIO" "START") - $sim_name            "
        echo "╠════════════════════════════════════════════╣"
        echo "  $(L "Fecha" "Date"): $current_date               "
        echo "  $(L "Carpeta" "Folder"): $folder                          "
        echo "  $(L "Simulación" "Simulation"): $sim_type                            "
        echo "╚════════════════════════════════════════════╝"
        echo ""
    } >> "$LOG_FILE"
}

# Función para mostrar banner de final de simulación individual
show_individual_simulation_end() {
    local sim_type="$1"      # MIN, ANE, NPT, NVT
    local folder="$2"        # Carpeta actual
    local step="$3"          # Paso de la simulación
    local status="$4"        # Éxito/Error
    local execution_time="$5" # Tiempo de ejecución (opcional)
    local current_date=$(date '+%Y-%m-%d %H:%M:%S')

    # Mapear códigos a nombres completos
    case $sim_type in
        "MIN") sim_name="$(L "MINIMIZACIÓN" "MINIMIZATION")" ;;
        "ANE") sim_name="ANNEALING" ;;
        "NPT") sim_name="$(L "EQUILIBRIO NPT" "NPT EQUILIBRATION")" ;;
        "NVT") sim_name="$(L "PRODUCCIÓN NVT" "NVT PRODUCTION")" ;;
        *) sim_name="$sim_type" ;;
    esac

    # Si no se proporciona tiempo, usar valor por defecto
    if [ -z "$execution_time" ]; then
        execution_time="--:--:--"
    fi

    # Banner para consola
    echo ""
    echo "╔════════════════════════════════════════════╗"
    echo "          $(L "FINAL" "END") - $sim_name                "
    echo "╠════════════════════════════════════════════╣"
    echo "  $(L "Fecha" "Date"): $current_date               "
    echo "  $(L "Carpeta" "Folder"): $folder                          "
    echo "  $(L "Estado" "Status"): $status                          "
    echo "  $(L "Tiempo" "Time"): $execution_time                    "
    echo "╚════════════════════════════════════════════╝"
    echo ""

    # Escribir al archivo de log
    {
        echo ""
        echo "╔════════════════════════════════════════════╗"
        echo "          $(L "FINAL" "END") - $sim_name                "
        echo "╠════════════════════════════════════════════╣"
        echo "  $(L "Fecha" "Date"): $current_date               "
        echo "  $(L "Carpeta" "Folder"): $folder                          "
        echo "  $(L "Estado" "Status"): $status                       "
        echo "  $(L "Tiempo" "Time"): $execution_time                    "
        echo "╚════════════════════════════════════════════╝"
        echo ""
    } >> "$LOG_FILE"
}

# Función para crear separadores de secciones en el log
log_section_separator() {
    local section_name="$1"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    {
        echo ""
        echo "════════════════════════════════════════════════════════════════"
        echo "                    $section_name"
        echo "                    [$timestamp]"
        echo "════════════════════════════════════════════════════════════════"
        echo ""
    } >> "$LOG_FILE"
}

# Función de logging autónoma
log_message() {
    local log_type="$1"    # Tipo de mensaje: INFO, SUCCESS, ERROR, WARNING, PROGRESS
    local message="$2"     # Mensaje a registrar
    local folder="$3"      # Carpeta actual (opcional)

    # Si no se ha inicializado el archivo de log, usar nombre por defecto
    if [ -z "$LOG_FILE" ]; then
        LOG_FILE="$ROOT_DIR/simulation_log_$(date +%Y.%m.%d_%H.%M.%S).log"
    fi

    # Formatear timestamp
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    # Formatear mensaje según el tipo
    case $log_type in
        "INFO")
            if [ -n "$folder" ]; then
                echo "$(L "[$timestamp] [INFO] Carpeta $folder: $message" "[$timestamp] [INFO] Folder $folder: $message")" >> "$LOG_FILE"
                echo "$(L "[$timestamp] [INFO] Carpeta $folder: $message" "[$timestamp] [INFO] Folder $folder: $message")"
            else
                echo "[$timestamp] [INFO] $message" >> "$LOG_FILE"
                echo "[$timestamp] [INFO] $message"
            fi
            ;;
        "SUCCESS")
            if [ -n "$folder" ]; then
                echo "$(L "[$timestamp] [✓] Carpeta $folder: $message" "[$timestamp] [✓] Folder $folder: $message")" >> "$LOG_FILE"
                echo "$(L "[$timestamp] [✓] Carpeta $folder: $message" "[$timestamp] [✓] Folder $folder: $message")"
            else
                echo "[$timestamp] [✓] $message" >> "$LOG_FILE"
                echo "[$timestamp] [✓] $message"
            fi
            ;;
        "ERROR")
            if [ -n "$folder" ]; then
                echo "$(L "[$timestamp] [✗] Carpeta $folder: ERROR - $message" "[$timestamp] [✗] Folder $folder: ERROR - $message")" >> "$LOG_FILE"
                echo "$(L "[$timestamp] [✗] Carpeta $folder: ERROR - $message" "[$timestamp] [✗] Folder $folder: ERROR - $message")"
            else
                echo "[$timestamp] [✗] ERROR - $message" >> "$LOG_FILE"
                echo "[$timestamp] [✗] ERROR - $message"
            fi
            ;;
        "WARNING")
            warning_count=$((warning_count + 1))
            if [ -n "$folder" ]; then
                echo "$(L "[$timestamp] [⚠ ] Carpeta $folder: ADVERTENCIA - $message" "[$timestamp] [⚠ ] Folder $folder: WARNING - $message")" >> "$LOG_FILE"
                echo "$(L "[$timestamp] [⚠ ] Carpeta $folder: ADVERTENCIA - $message" "[$timestamp] [⚠ ] Folder $folder: WARNING - $message")"
            else
                echo "$(L "[$timestamp] [⚠ ] ADVERTENCIA - $message" "[$timestamp] [⚠ ] WARNING - $message")" >> "$LOG_FILE"
                echo "$(L "[$timestamp] [⚠ ] ADVERTENCIA - $message" "[$timestamp] [⚠ ] WARNING - $message")"
            fi
            ;;
        "PROGRESS")
            echo "$(L "[$timestamp] [PROGRESO] $message" "[$timestamp] [PROGRESS] $message")" >> "$LOG_FILE"
            echo "$(L "[$timestamp] [PROGRESO] $message" "[$timestamp] [PROGRESS] $message")"
            ;;
    esac
}

# Función para registrar resumen final
#   $1 = procesadas OK, $2 = errores, $3 = advertencias, $4 = estado,
#   $5 = fallos de posprocesamiento, $6 = simulaciones bloqueadas
log_summary() {
    local total_processed="$1"
    local errors="$2"
    local warnings="$3"
    local status="$4"
    local postproc="${5:-0}"
    local blocked="${6:-0}"

    {
        echo ""
        echo "$(L "========== RESUMEN FINAL ==========" "========== FINAL SUMMARY ==========")"
        echo "$(L "Simulaciones correctas: $total_processed" "Successful simulations: $total_processed")"
        echo "$(L "Errores encontrados: $errors" "Errors found: $errors")"
        echo "$(L "Fallos de posprocesamiento (gmx energy, mdrun OK): $postproc" "Post-processing failures (gmx energy, mdrun OK): $postproc")"
        echo "$(L "Bloqueadas por dependencias / cola detenida: $blocked" "Blocked by dependencies / stopped queue: $blocked")"
        echo "$(L "Advertencias: $warnings" "Warnings: $warnings")"
        echo "$(L "Estado final: $status" "Final status: $status")"
        echo "==================================="
        echo ""
    } >> "$LOG_FILE"

    # Mostrar banner de finalización
    if [ "$errors" -gt 0 ] || [ "$blocked" -gt 0 ]; then
        show_simulation_end_banner "$(L "✗ Con errores ($errors; bloqueadas: $blocked)" "✗ With errors ($errors; blocked: $blocked)")"
    elif [ "$postproc" -gt 0 ]; then
        show_simulation_end_banner "$(L "✗ Posprocesamiento incompleto ($postproc)" "✗ Incomplete post-processing ($postproc)")"
    elif [ "$warnings" -eq 0 ]; then
        show_simulation_end_banner "$(L "✓ Éxito" "✓ Success")"
    else
        show_simulation_end_banner "$(L "✓ Éxito (advertencias: $warnings)" "✓ Success (warnings: $warnings)")"
    fi
}

# Ejecuta un comando de GROMACS SIN eval: cada argumento viaja literal.
#   $1 = descripción
#   $2 = "true" para mostrar la salida en consola además del log
#   $3 = texto para la entrada estándar ("" = entrada vacía)
#   $4... = comando y sus argumentos
execute_gromacs_command() {
    local command_description="$1"
    local show_output="$2"
    local stdin_text="$3"
    shift 3
    local -a cmd=("$@")

    local timestamp cmd_str
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    cmd_str=$(printf '%q ' "${cmd[@]}")

    # Escribir encabezado del comando en el log
    {
        echo ""
        echo "────────────────────────────────────────────"
        echo "[$timestamp] $(L "EJECUTANDO" "RUNNING"): $command_description"
        echo "$(L "COMANDO" "COMMAND"): ${cmd_str% }"
        echo "$(L "DIRECTORIO ACTUAL" "WORKING DIRECTORY"): $(pwd)"
        echo "────────────────────────────────────────────"
    } >> "$LOG_FILE"

    # Mostrar en consola qué comando se está ejecutando
    if [ "$show_output" = "true" ]; then
        echo "$(L "[$timestamp] Ejecutando: $command_description" "[$timestamp] Running: $command_description")"
    fi

    # Ejecutar el comando y capturar salida en tiempo real
    local exit_code=0

    if [ "$show_output" = "true" ]; then
        # Mostrar en consola Y guardar en log
        "${cmd[@]}" < <(printf '%s' "$stdin_text") 2>&1 | tee -a "$LOG_FILE"
        exit_code=${PIPESTATUS[0]}
    else
        # Solo guardar en log
        "${cmd[@]}" < <(printf '%s' "$stdin_text") >> "$LOG_FILE" 2>&1
        exit_code=$?
    fi

    # Esperar un momento para que GROMACS termine de escribir logs
    sleep 1

    # Escribir resultado del comando
    {
        echo "────────────────────────────────────────────"
        if [ $exit_code -eq 0 ]; then
            echo "[$timestamp] ✓ $(L "COMPLETADO" "COMPLETED"): $command_description (Exit code: $exit_code)"
        else
            echo "[$timestamp] ✗ ERROR: $command_description (Exit code: $exit_code)"
        fi
        echo "────────────────────────────────────────────"
        echo ""
    } >> "$LOG_FILE"

    return $exit_code
}

# Muestra en consola los WARNING / errores de grompp registrados en el log
# desde el byte $1 (inicio de ese grompp), para que el diagnóstico sea visible.
show_grompp_diagnostics() {
    local start_off="$1" diag
    diag=$(tail -c +"$(( start_off + 1 ))" "$LOG_FILE" 2>/dev/null | awk '
        /^(WARNING [0-9]+ \[|ERROR [0-9]+ \[|Fatal error:)/ { p = 1 }
        p { print "    " $0 }
        p && /^[ \t]*$/ { p = 0 }
    ')
    if [ -n "$diag" ]; then
        echo "$(L "Diagnóstico de grompp (también en $LOG_FILE):" "grompp diagnostics (also in $LOG_FILE):")"
        echo "$diag"
    fi
}

# Función para ejecutar grompp
#   $1 = .mdp, $2 = coordenadas (-c), $3 = topología, $4 = .tpr de salida,
#   $5 = descripción, $6 = checkpoint de la etapa anterior para "-t" (opcional)
# Por defecto NO se usa -maxwarn: cualquier WARNING detiene la etapa.
run_grompp() {
    local mdp_file="$1"
    local coord_file="$2"
    local topology_file="$3"
    local output_file="$4"
    local description="${5:-GROMPP}"
    local checkpoint_file="${6:-}"

    local -a grompp_cmd=("$GMX_EXE" grompp -f "$mdp_file" -c "$coord_file" -p "$topology_file" -o "$output_file")
    if [ -n "$checkpoint_file" ]; then
        grompp_cmd+=(-t "$checkpoint_file")
    fi
    if [ -n "$MAXWARN" ]; then
        grompp_cmd+=(-maxwarn "$MAXWARN")
    fi

    local start_off rc
    start_off=$(wc -c < "$LOG_FILE")
    execute_gromacs_command "$description" false "" "${grompp_cmd[@]}"
    rc=$?

    if [ $rc -ne 0 ]; then
        show_grompp_diagnostics "$start_off"
    fi
    return $rc
}

# Función para ejecutar mdrun (modo sin barras)
#   $1 = deffnm, $2 = descripción, $3... = parámetros internos (ej: -cpi x.cpt)
run_mdrun() {
    local deffnm="$1"
    local description="${2:-MDRUN}"
    shift 2

    build_mdrun_cmd "$deffnm" "$@"
    execute_gromacs_command "$description" true "" "${MDRUN_CMD[@]}"
    return $?
}

# ==========================================
#       BARRAS DE PROGRESO
# ==========================================
TOTAL_SIMULATIONS=0   # se calcula antes del bucle principal
attempted_count=0     # simulaciones ya procesadas (completadas, saltadas o fallidas)
CURRENT_SIM=0         # posición (1..TOTAL) de la simulación en curso

BAR_LAST_LEN=0    # largo visible de la última línea de barra dibujada (0 = no hay)
BAR_LAST_COLS=0   # ancho de la consola cuando se dibujó

# Dibuja la línea de progreso borrando antes la anterior.
#   $1 = texto, $2 = largo visible del texto, $3 = ancho actual de la consola
# Si la consola cambió de tamaño desde el último dibujo, la terminal pudo haber
# partido la barra vieja en varias filas: se sube hasta su primera fila y se
# borra todo hacia abajo antes de redibujar con el ancho nuevo.
draw_line() {
    local text="$1" len="$2" cols="$3"
    if (( BAR_LAST_LEN > 0 && cols != BAR_LAST_COLS )); then
        local rows=$(( (BAR_LAST_LEN + cols - 1) / cols ))
        (( rows > 1 )) && printf '\033[%dA' $(( rows - 1 ))
    fi
    printf '\r\033[J%s' "$text"
    BAR_LAST_LEN=$len
    BAR_LAST_COLS=$cols
}

# Dibuja una barra en la línea actual (se repinta con \r)
#   $1 = valor actual, $2 = total, $3 = texto que va tras el porcentaje
render_bar() {
    local current="$1" total="$2" suffix_text="$3"

    # Si stdout no es terminal, no ensuciamos la salida
    [ -t 1 ] || return 0

    # Ancho actual de la consola (se relee en cada repintado)
    local cols
    cols=$(tput cols 2>/dev/null || echo 80)

    (( total <= 0 )) && total=1
    (( current < 0 )) && current=0
    (( current > total )) && current=$total

    local pct=$(( 100 * current / total ))
    local sufijo
    sufijo=$(printf " %3d%%  %s" "$pct" "$suffix_text")

    # cols - corchetes (2) - sufijo - 1 de margen para evitar el salto de línea
    local ancho=$(( cols - 2 - ${#sufijo} - 1 ))
    (( ancho < 5 )) && ancho=5

    local llenos=$(( ancho * current / total ))
    local vacios=$(( ancho - llenos ))

    local barra_llena barra_vacia
    printf -v barra_llena '%*s' "$llenos" ''
    printf -v barra_vacia '%*s' "$vacios" ''
    barra_llena=${barra_llena// /█}
    barra_vacia=${barra_vacia// /░}

    draw_line "${barra_llena}${barra_vacia}${sufijo}" "$(( 2 + ancho + ${#sufijo} ))" "$cols"
}

# Etiqueta de posición en la cola, para añadir a la barra de pasos: "  · Sim 2/6"
queue_tag() {
    (( TOTAL_SIMULATIONS > 0 && CURRENT_SIM > 0 )) || return 0
    printf ' · Sim %d/%d' "$CURRENT_SIM" "$TOTAL_SIMULATIONS"
}

# Línea de cola al INICIAR una simulación (solo en terminal). Deja claro que el
# porcentaje cuenta simulaciones ya terminadas, sin incluir la que arranca:
#   "Sim 2/6 en curso · 1/6 procesadas (16%)"
render_global_bar() {
    [ -t 1 ] || return 0
    (( TOTAL_SIMULATIONS > 0 )) || return 0
    local pct=$(( 100 * attempted_count / TOTAL_SIMULATIONS ))
    printf "$(L "Sim %d/%d en curso · %d/%d procesadas (%d%%)\n" "Sim %d/%d running · %d/%d processed (%d%%)\n")" \
        "$CURRENT_SIM" "$TOTAL_SIMULATIONS" "$attempted_count" "$TOTAL_SIMULATIONS" "$pct"
}

# Estado de la cola al TERMINAR cada simulación (también va al log):
#   "Cola: 2/6 procesadas (33%) · ✓ 2  ✗ 0"
# Al procesar la última simulación marca 6/6 (100%) y "cola finalizada".
report_queue_status() {
    (( TOTAL_SIMULATIONS > 0 )) || return 0
    local pct=$(( 100 * attempted_count / TOTAL_SIMULATIONS ))
    local msg="$(L "Cola: $attempted_count/$TOTAL_SIMULATIONS procesadas ($pct%) · ✓ $processed_count  ✗ $error_count" "Queue: $attempted_count/$TOTAL_SIMULATIONS processed ($pct%) · ✓ $processed_count  ✗ $error_count")"
    (( postproc_count > 0 )) && msg="$(L "$msg  ⚠ $postproc_count (solo gmx energy)" "$msg  ⚠ $postproc_count (gmx energy only)")"
    (( blocked_count > 0 )) && msg="$(L "$msg  ⊘ $blocked_count bloqueadas" "$msg  ⊘ $blocked_count blocked")"
    if (( attempted_count >= TOTAL_SIMULATIONS )); then
        msg="$(L "$msg · cola finalizada" "$msg · queue finished")"
    fi
    log_message "PROGRESS" "$msg"
}

# Barra de pasos de la simulación en curso (sin salto de línea)
#   $1 = paso actual, $2 = nsteps, $3 = prefijo (opcional),
#   $4 = texto de ETA (opcional, ej: " · ETA Mié 02/12 · 14:30:12")
render_step_bar() {
    local step="$1" total="$2" prefix="${3:-$(L "Paso" "Step")}" eta="${4:-}"
    [ -t 1 ] || return 0
    local tag
    tag=$(queue_tag)
    if (( total > 0 )); then
        render_bar "$step" "$total" "$prefix $step/$total$tag$eta"
    else
        local texto="$(L "$prefix $step (nsteps no definido)$tag" "$prefix $step (nsteps not defined)$tag")"
        draw_line "$texto" "${#texto}" "$(tput cols 2>/dev/null || echo 80)"
    fi
}

# Hora estimada de término (ETA) a partir de la velocidad observada de mdrun.
#   $1 = paso actual, $2 = nsteps, $3 = paso de referencia, $4 = epoch de referencia
#   (primer paso visto en este mdrun y el instante en que se vio; así no cuenta
#   el arranque de mdrun ni los pasos ya hechos antes de un -cpi).
# Imprime " · ETA Mié 02/12 · 14:30:12" (inglés: " · ETA Wed 02 Dec · 14:30:12")
# (+ "(+1d)" si termina otro día), o
# " · ETA calculando…" si aún no hay datos suficientes. Sin nsteps no imprime nada.
format_step_eta() {
    local step="$1" total="$2" ref_step="$3" ref_time="$4"
    (( total > 0 )) || return 0
    local now elapsed done_steps
    now=$(date +%s)
    elapsed=$(( now - ref_time ))
    done_steps=$(( step - ref_step ))
    # Al menos 5 s de medida y algún paso avanzado
    if (( ref_time <= 0 || elapsed < 5 || done_steps <= 0 )); then
        printf ' · ETA %s' "$(L 'calculando…' 'calculating…')"
        return 0
    fi
    local remaining=$(( total - step ))
    (( remaining < 0 )) && remaining=0
    # segundos restantes = pasos restantes * (tiempo / pasos hechos), redondeado
    local secs=$(( (remaining * elapsed + done_steps / 2) / done_steps ))
    local end=$(( now + secs ))
    local -a dias
    if [ "$UI_LANG" = "en" ]; then
        dias=(Sun Mon Tue Wed Thu Fri Sat)
    else
        dias=(Dom Lun Mar Mié Jue Vie Sáb)
    fi
    local wd fecha hora extra=""
    wd=$(date -d "@$end" +%w 2>/dev/null) || return 0
    if [ "$UI_LANG" = "en" ]; then
        fecha=$(LC_TIME=C date -d "@$end" '+%d %b')
    else
        fecha=$(date -d "@$end" +%d/%m)
    fi
    hora=$(date -d "@$end" +%H:%M:%S)
    local ddiff=$(( ( $(date -d "$(date -d "@$end" +%F)" +%s) - $(date -d "$(date +%F)" +%s) + 43200 ) / 86400 ))
    (( ddiff > 0 )) && extra=" (+${ddiff}d)"
    printf ' · ETA %s %s · %s%s' "${dias[$wd]}" "$fecha" "$hora" "$extra"
}

# Lee un valor de un .mdp (ignora comentarios, mayúsculas y guiones/guiones bajos)
#   $1 = archivo .mdp, $2 = clave en minúsculas con guiones (ej: nsteps, integrator)
get_mdp_value() {
    awk -v key="$2" '
        { sub(/;.*/, "") }
        index($0, "=") {
            k = substr($0, 1, index($0, "=") - 1)
            v = substr($0, index($0, "=") + 1)
            gsub(/[ \t\r]/, "", k); gsub(/[ \t\r]/, "", v)
            k = tolower(k); gsub(/_/, "-", k)
            if (k == key) val = v
        }
        END { print val }
    ' "$1" 2>/dev/null
}

# Paso actual de mdrun. Se usan dos fuentes y se toma el mayor:
#  (1) la salida de "mdrun -v" que queda en $LOG_FILE (solo desde el byte $1,
#      donde empezó este mdrun). Con descomposición de dominios la línea trae
#      un prefijo, por eso "step N" se busca en cualquier parte de la línea:
#        "step 1200, will finish ..."
#        "vol 0.80  imb F  2% pme/F 0.9 step 1200, will finish ..."
#        "Step=   12, Dmax= ..."   (minimización)
#  (2) la tabla "Step Time" del ${deffnm}.log de GROMACS ($2), cada nstlog pasos
get_current_step_from_log() {
    local start_off="$1" mdlog="${2:-}"
    local size from s1 s2=0
    size=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
    from=$(( size - 16384 ))
    (( from < start_off )) && from=$start_off

    s1=$(tail -c +"$(( from + 1 ))" "$LOG_FILE" 2>/dev/null | tr '\r' '\n' | awk '
        match($0, /(^|[^A-Za-z0-9])[Ss]tep[= \t]+[0-9]+/) {
            s = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", s); step = s + 0
        }
        /converge/ && match($0, /in [0-9]+ steps/) {
            s = substr($0, RSTART + 3, RLENGTH - 9); step = s + 0
        }
        END { print step + 0 }
    ')

    if [ -n "$mdlog" ] && [ -f "$mdlog" ]; then
        s2=$(tail -n 400 "$mdlog" 2>/dev/null | awk '
            /^[ \t]*Step[ \t]+Time/ { found = 1; next }
            found && /^[ \t]*[0-9]+[ \t]+[-0-9.eE+]+[ \t]*$/ { step = $1 + 0; found = 0 }
            END { print step + 0 }
        ')
    fi
    (( s2 > s1 )) && s1=$s2
    echo "$s1"
}

# mdrun en segundo plano con barra de pasos en tiempo real
#   $1 = deffnm, $2 = descripción, $3 = ruta al .mdp (absoluta; "" si no hay),
#   $4... = parámetros internos (ej: -cpi x.cpt), pasados como argumentos literales.
#   Si no hay .mdp, el llamador puede fijar PROGRESS_NSTEPS / PROGRESS_INTEGRATOR.
run_mdrun_with_progress() {
    local deffnm="$1"
    local description="${2:-MDRUN}"
    local mdp_file="${3:-}"
    shift 3
    local -a extra_args=("$@")

    # Sin terminal (salida redirigida): comportamiento original, sin barras
    if [ ! -t 1 ]; then
        run_mdrun "$deffnm" "$description" "${extra_args[@]}"
        return $?
    fi

    build_mdrun_cmd "$deffnm" "${extra_args[@]}"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    # Encabezado en el log (mismo estilo que execute_gromacs_command)
    {
        echo ""
        echo "────────────────────────────────────────────"
        echo "[$timestamp] $(L "EJECUTANDO" "RUNNING"): $description"
        echo "$(L "COMANDO" "COMMAND"): $(printf '%q ' "${MDRUN_CMD[@]}" | sed 's/ $//')"
        echo "$(L "DIRECTORIO ACTUAL" "WORKING DIRECTORY"): $(pwd)"
        echo "────────────────────────────────────────────"
    } >> "$LOG_FILE"

    # TOTAL de pasos e integrador, leídos del .mdp
    local nsteps=0 integrator=""
    if [ -n "$mdp_file" ] && [ -f "$mdp_file" ]; then
        nsteps=$(get_mdp_value "$mdp_file" "nsteps")
        integrator=$(get_mdp_value "$mdp_file" "integrator")
    fi
    if [ -z "$mdp_file" ] && [ -n "${PROGRESS_NSTEPS:-}" ]; then
        nsteps="$PROGRESS_NSTEPS"
        integrator="${PROGRESS_INTEGRATOR:-}"
    fi
    [[ "$nsteps" =~ ^[0-9]+$ ]] || nsteps=0

    # mdrun en segundo plano; su salida (-v) va al log
    local start_off
    start_off=$(wc -c < "$LOG_FILE")
    "${MDRUN_CMD[@]}" < /dev/null >> "$LOG_FILE" 2>&1 &
    local mdrun_pid=$!

    # Repintado de la barra cada segundo. Si se redimensiona la consola
    # (SIGWINCH), la espera se interrumpe y la barra se borra y redibuja ya.
    BAR_LAST_LEN=0
    trap ':' WINCH
    local step=0 eta="" ref_step=-1 ref_time=0
    local step_word
    step_word=$(L "Paso" "Step")
    # La minimización puede converger mucho antes de nsteps: ahí no hay ETA fiable
    local show_eta=1
    case "$integrator" in steep|cg|l-bfgs) show_eta=0 ;; esac
    while kill -0 "$mdrun_pid" 2>/dev/null; do
        step=$(get_current_step_from_log "$start_off" "${deffnm}.log")
        if (( show_eta && nsteps > 0 )); then
            # Referencia: primer paso > 0 observado (tras el arranque / -cpi)
            if (( ref_step < 0 && step > 0 )); then
                ref_step=$step
                ref_time=$(date +%s)
            fi
            eta=$(format_step_eta "$step" "$nsteps" "$ref_step" "$ref_time")
        fi
        render_step_bar "$step" "$nsteps" "$step_word" "$eta"
        sleep 1 &
        wait $! 2>/dev/null
    done
    wait "$mdrun_pid"
    local exit_code=$?

    # Barra final
    step=$(get_current_step_from_log "$start_off" "${deffnm}.log")
    local tag
    tag=$(queue_tag)
    if [ $exit_code -eq 0 ]; then
        if (( nsteps > 0 )); then
            case "$integrator" in
                steep|cg|l-bfgs)
                    # Minimización: puede converger antes de nsteps
                    render_bar "$nsteps" "$nsteps" "$(L "✓ Terminó en paso $step (máx. $nsteps)$tag" "✓ Finished at step $step (max. $nsteps)$tag")" ;;
                *)
                    render_bar "$nsteps" "$nsteps" "$(L "✓ Paso $nsteps/$nsteps$tag" "✓ Step $nsteps/$nsteps$tag")" ;;
            esac
        else
            local texto="$(L "✓ Terminó en paso $step$tag" "✓ Finished at step $step$tag")"
            draw_line "$texto" "${#texto}" "$(tput cols 2>/dev/null || echo 80)"
        fi
    else
        render_step_bar "$step" "$nsteps" "$(L "✗ Paso" "✗ Step")"
    fi
    echo ""
    trap - WINCH
    BAR_LAST_LEN=0

    # Cierre en el log
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    {
        echo "────────────────────────────────────────────"
        if [ $exit_code -eq 0 ]; then
            echo "[$timestamp] ✓ $(L "COMPLETADO" "COMPLETED"): $description (Exit code: $exit_code)"
        else
            echo "[$timestamp] ✗ ERROR: $description (Exit code: $exit_code)"
        fi
        echo "────────────────────────────────────────────"
        echo ""
    } >> "$LOG_FILE"

    return $exit_code
}

# Función para ejecutar energy (sin eval; las selecciones van por entrada estándar)
#   $1 = selecciones (una por línea, terminadas en 0), $2 = .edr, $3 = .xvg, $4 = descripción
run_energy() {
    local input_selections="$1"
    local edr_file="$2"
    local output_file="$3"
    local description="${4:-ENERGY}"

    execute_gromacs_command "$description" false "$input_selections" \
        "$GMX_EXE" energy -f "$edr_file" -o "$output_file"
    return $?
}

# ==========================================
#       NUEVO SISTEMA DE PARSING MDP CON NUMERACIÓN
# ==========================================

# Función para parsear nombres de archivos MDP con numeración
parse_mdp_filename() {
    local filename="$1"
    local basename=$(basename "$filename" .mdp)

    # Dividir por guiones: formato "numero-carpeta-referencia-simulacion"
    IFS='-' read -ra parts <<< "$basename"

    if [ ${#parts[@]} -lt 4 ]; then
        echo "$(L "ERROR: Formato de archivo MDP incorrecto: $filename" "ERROR: Wrong MDP file name format: $filename")" >&2
        return 1
    fi

    # Primera parte es el número de orden
    local order_number="${parts[0]}"

    # Segunda parte es la carpeta de simulación
    local simulation_folder="${parts[1]}"

    # El resto excepto la última parte es la referencia
    local reference_parts=("${parts[@]:2:${#parts[@]}-3}")
    local reference=$(IFS='-'; echo "${reference_parts[*]}")

    # Última parte es el nombre de simulación
    local simulation_name="${parts[-1]}"

    # Convertir referencias con guiones bajos a rutas
    reference=$(echo "$reference" | sed 's/_/\//g')

    echo "$order_number|$simulation_folder|$reference|$simulation_name"
}

# Función para encontrar y ordenar archivos MDP por número
find_and_sort_mdps() {
    local mdps_dir="$1"
    find "$mdps_dir" -name "*.mdp" -type f | while read -r mdp_file; do
        if result=$(parse_mdp_filename "$mdp_file"); then
            echo "$result|$mdp_file"
        fi
    done | sort -t'|' -k1,1n
}

# Función para determinar la ruta correcta del archivo de coordenadas
get_coordinate_file_path() {
    local reference_path="$1"
    local simulation_folder="$2"
    local simulation_name="$3"

    if [ "$reference_path" = "Base" ]; then
        # Usar archivos iniciales de la carpeta base - ruta absoluta desde directorio raíz
        echo "$init_gro"
    else
        # Si la referencia contiene una carpeta diferente a la actual, es una referencia externa
        if [[ "$reference_path" == */* ]] && [[ "$reference_path" != "$simulation_folder"* ]]; then
            # Referencia a otra carpeta (ej: 150/NVT desde 160)
            echo "${reference_path}/${reference_path##*/}.gro"
        else
            # Referencia dentro de la misma carpeta (ej: MIN -> 150/MIN/MIN.gro)
            local ref_name="$reference_path"
            if [[ "$reference_path" == */* ]]; then
                ref_name="${reference_path##*/}"
            fi
            echo "${simulation_folder}/${ref_name}/${ref_name}.gro"
        fi
    fi
}

# Función para obtener la ruta correcta del archivo MDP
get_mdp_file_path() {
    local mdp_file="$1"

    # Si el archivo MDP ya tiene ruta completa, usarla
    if [[ "$mdp_file" == MDPs/* ]]; then
        echo "$mdp_file"
    else
        echo "MDPs/$mdp_file"
    fi
}

# ==========================================
#  EXTRACCIÓN DE ENERGÍAS (por nombre de término, no por índice fijo)
#  Los índices de "gmx energy" cambian según el campo de fuerza, el
#  termostato/barostato y el ensamble, así que se lee la tabla de términos
#  del .edr y se busca cada término por su nombre.
#  Soporta NPT.Berendsen, NPT.Crescale, NPT.Parrinello…
# ==========================================
ENERGY_TERMS=""   # tabla "indice|nombre" del .edr consultado

# Lee la lista de términos de un .edr (el menú que imprime "gmx energy")
#   $1 = archivo .edr
probe_energy_terms() {
    local edr="$1"
    ENERGY_TERMS=""
    [ -f "$edr" ] || return 1

    local tmpdir
    tmpdir=$(mktemp -d 2>/dev/null) || return 1

    # Se envía solo "0" (terminar selección): gmx imprime el menú y sale.
    # El .xvg de prueba va a un directorio temporal que se borra después.
    ENERGY_TERMS=$(printf '0\n' | "$GMX_EXE" energy -f "$PWD/$edr" -o "$tmpdir/probe.xvg" 2>&1 | awk '
        # Líneas del menú: empiezan con un número y siguen con un nombre
        $1 ~ /^[0-9]+$/ && NF >= 2 && $2 !~ /^[0-9.]+$/ {
            idx = ""; name = ""
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^[0-9]+$/) {
                    if (idx != "") print idx "|" name
                    idx = $i; name = ""
                } else {
                    name = (name == "" ? $i : name " " $i)
                }
            }
            if (idx != "") print idx "|" name
        }')
    rm -rf "$tmpdir"

    [ -n "$ENERGY_TERMS" ]
}

# Devuelve el índice del término $1 en ENERGY_TERMS (vacío si no existe).
# Compara sin distinguir mayúsculas y sin la unidad final: "Pressure (bar)" -> "pressure"
find_energy_term_index() {
    local wanted="$1"
    printf '%s\n' "$ENERGY_TERMS" | awk -F'|' -v w="$wanted" '
        {
            n = tolower($2)
            sub(/[- ]?\([^)]*\)$/, "", n)
            if (n == tolower(w)) { print $1; exit }
        }'
}

# Extrae uno o varios términos a un .xvg
#   $1 = .edr, $2 = .xvg de salida, $3 = descripción, $4... = nombres de términos
# Devuelve 0 solo si gmx energy terminó bien Y el .xvg existe y no está vacío.
extract_energy_terms() {
    local edr="$1" out_file="$2" description="$3"
    shift 3

    local term idx selection="" found=0 missing=""
    for term in "$@"; do
        idx=$(find_energy_term_index "$term")
        if [ -n "$idx" ]; then
            selection+="${idx}"$'\n'
            found=$((found + 1))
        else
            missing="$missing $term"
        fi
    done

    if [ -n "$missing" ]; then
        log_message "WARNING" "$(L "Términos no encontrados en $edr:$missing" "Terms not found in $edr:$missing")"
    fi
    if [ "$found" -eq 0 ]; then
        log_message "WARNING" "$(L "No se genera $out_file (ningún término disponible en $edr)" "$out_file is not generated (no term available in $edr)")"
        return 1
    fi

    if ! run_energy "${selection}0"$'\n' "$edr" "$out_file" "$description"; then
        log_message "ERROR" "$(L "gmx energy falló al generar $out_file" "gmx energy failed to generate $out_file")"
        return 1
    fi
    if [ ! -s "$out_file" ]; then
        log_message "ERROR" "$(L "gmx energy terminó pero $out_file no existe o está vacío" "gmx energy finished but $out_file is missing or empty")"
        return 1
    fi
    return 0
}

# Devuelve 0 si todo salió bien; 1 si falló cualquier extracción (posprocesamiento)
extract_energy_files() {
    local simulation_name="$1"
    local edr="${simulation_name}.edr"
    local rc=0

    if ! probe_energy_terms "$edr"; then
        log_message "ERROR" "$(L "No se pudo leer la lista de términos de $edr; no se extraen energías" "Could not read the term list of $edr; energies are not extracted")"
        return 1
    fi

    case "$simulation_name" in
        MIN*)
            extract_energy_terms "$edr" "potential.xvg" "ENERGY-${simulation_name}" Potential || rc=1
            ;;
        NPT*)
            extract_energy_terms "$edr" "temp-press.xvg" "ENERGY-${simulation_name}" Temperature Pressure || rc=1
            extract_energy_terms "$edr" "Volumen.xvg"    "VOLUMEN-${simulation_name}" Volume || rc=1
            ;;
        *)
            extract_energy_terms "$edr" "temp-press.xvg" "ENERGY-${simulation_name}" Temperature Pressure || rc=1
            ;;
    esac
    return $rc
}

# ¿Existen los .xvg de energía esperados para este tipo de simulación?
#   $1 = carpeta de la simulación, $2 = nombre
energy_outputs_present() {
    local sim_path="$1" simulation_name="$2"
    case "$simulation_name" in
        MIN*) [ -s "$sim_path/potential.xvg" ] ;;
        NPT*) [ -s "$sim_path/temp-press.xvg" ] && [ -s "$sim_path/Volumen.xvg" ] ;;
        *)    [ -s "$sim_path/temp-press.xvg" ] ;;
    esac
}

# ==========================================
#  ESTADO DE UNA SIMULACIÓN (COMPLETED / INTERRUPTED / FAILED)
#  Ya no se basa en "existen .gro y .xvg". Se cruzan:
#    - el .tpr (nsteps e integrador que se pretendían ejecutar),
#    - el .log de mdrun ("Finished mdrun" y el ÚLTIMO paso realmente escrito),
#    - la coherencia entre el .tpr y el .mdp, y la presencia de .gro/.edr.
# ==========================================

# Valor de una clave del inputrec dentro de un .tpr (gmx dump). $1 = .tpr, $2 = clave
tpr_value() {
    "$GMX_EXE" dump -s "$1" 2>&1 < /dev/null | awk -v k="$2" '
        {
            line = $0
            sub(/^[ \t]+/, "", line)
            if (index(line, k) == 1) {
                rest = substr(line, length(k) + 1)
                if (rest ~ /^[ \t]*=/) {
                    sub(/^[ \t]*=[ \t]*/, "", rest)
                    gsub(/[ \t\r]+$/, "", rest)
                    print rest
                    exit
                }
            }
        }'
}

# Último paso registrado en la tabla "Step Time" del .log de GROMACS ($1)
log_last_step() {
    [ -f "$1" ] || { echo 0; return; }
    tail -n 3000 "$1" 2>/dev/null | awk '
        /^[ \t]*Step[ \t]+Time/ { found = 1; next }
        found && /^[ \t]*[0-9]+[ \t]+[-0-9.eE+]+[ \t]*$/ { step = $1 + 0; found = 0 }
        END { printf "%.0f\n", step + 0 }
    '
}

# Integradores de dinámica (los que tienen estado de velocidades que arrastrar)
is_dynamics_integrator() {
    case "$1" in
        md|md-vv|md-vv-avek|sd|bd) return 0 ;;
        *) return 1 ;;
    esac
}

# Clasifica la parte mdrun de una simulación. Resultado en MD_STATE / MD_STATE_REASON:
#   NOT_STARTED  no hay .tpr: hay que ejecutarla desde grompp
#   INTERRUPTED  hay progreso válido pero faltan pasos: reanudar (-cpi) si hay checkpoint
#   FAILED       estado incongruente: NO se toca nada, se exige revisión manual
#   COMPLETED    mdrun llegó al paso final previsto y las salidas son coherentes
#   $1 = carpeta de la simulación, $2 = nombre, $3 = ruta ABSOLUTA al .mdp (opcional)
MD_STATE=""
MD_STATE_REASON=""
classify_md_state() {
    local sim_path="$1" name="$2" mdp_file="${3:-}"
    local tpr="$sim_path/$name.tpr" mdlog="$sim_path/$name.log"
    local gro="$sim_path/$name.gro" edr="$sim_path/$name.edr"
    local integrator nsteps_tpr nsteps_mdp="" target last_step finished=0

    MD_STATE="NOT_STARTED"
    MD_STATE_REASON=""

    if [ ! -d "$sim_path" ]; then
        MD_STATE_REASON="$(L "no existe la carpeta" "the folder does not exist")"
        return 0
    fi
    if [ ! -f "$tpr" ]; then
        MD_STATE_REASON="$(L "no existe el .tpr" "the .tpr does not exist")"
        return 0
    fi

    integrator=$(tpr_value "$tpr" integrator)
    nsteps_tpr=$(tpr_value "$tpr" nsteps)
    if [ -n "$mdp_file" ] && [ -f "$mdp_file" ]; then
        nsteps_mdp=$(get_mdp_value "$mdp_file" nsteps)
        [ -n "$integrator" ] || integrator=$(get_mdp_value "$mdp_file" integrator)
    fi

    # El .tpr debe corresponder al .mdp actual (salvo extensión hecha con --extend)
    if [[ "$nsteps_tpr" =~ ^-?[0-9]+$ ]] && [[ "$nsteps_mdp" =~ ^-?[0-9]+$ ]] \
        && [ "$nsteps_tpr" != "$nsteps_mdp" ] && [ ! -f "$sim_path/$name.extended" ]; then
        MD_STATE="FAILED"
        MD_STATE_REASON="$(L "el .tpr tiene nsteps=$nsteps_tpr pero el .mdp actual tiene nsteps=$nsteps_mdp (cálculo anterior o .mdp modificado)" "the .tpr has nsteps=$nsteps_tpr but the current .mdp has nsteps=$nsteps_mdp (previous run or modified .mdp)")"
        return 0
    fi
    target="${nsteps_tpr:-$nsteps_mdp}"

    # Sin .log, mdrun no llegó a empezar. Si hay salidas sin .log, es incongruente.
    if [ ! -f "$mdlog" ]; then
        if [ -f "$gro" ] || [ -f "$edr" ]; then
            MD_STATE="FAILED"
            MD_STATE_REASON="$(L "hay .gro/.edr pero falta ${name}.log: salidas de origen desconocido" ".gro/.edr exist but ${name}.log is missing: outputs of unknown origin")"
        else
            MD_STATE="INTERRUPTED"
            MD_STATE_REASON="$(L "existe el .tpr pero mdrun no llegó a escribir el .log" "the .tpr exists but mdrun never wrote the .log")"
        fi
        return 0
    fi

    grep -q 'Finished mdrun' "$mdlog" 2>/dev/null && finished=1
    last_step=$(log_last_step "$mdlog")

    if [ "$finished" -ne 1 ]; then
        MD_STATE="INTERRUPTED"
        MD_STATE_REASON="$(L "el log no contiene 'Finished mdrun' (último paso registrado: $last_step de ${target:-?})" "the log does not contain 'Finished mdrun' (last recorded step: $last_step of ${target:-?})")"
        return 0
    fi

    case "$integrator" in
        steep|cg|l-bfgs)
            # Una minimización puede converger antes de nsteps: basta con que mdrun haya terminado
            if [ -f "$gro" ]; then
                MD_STATE="COMPLETED"
            else
                MD_STATE="FAILED"
                MD_STATE_REASON="$(L "el log indica fin de mdrun pero falta ${name}.gro" "the log shows that mdrun finished but ${name}.gro is missing")"
            fi
            ;;
        *)
            if [[ "$target" =~ ^[0-9]+$ ]] && [ "$target" -gt 0 ] && [ "$last_step" -lt "$target" ]; then
                MD_STATE="INTERRUPTED"
                MD_STATE_REASON="$(L "mdrun terminó (señal o límite de tiempo) en el paso $last_step de $target" "mdrun stopped (signal or time limit) at step $last_step of $target")"
            elif [ ! -f "$gro" ] || [ ! -f "$edr" ]; then
                MD_STATE="FAILED"
                MD_STATE_REASON="$(L "el log indica el paso final pero faltan ${name}.gro y/o ${name}.edr" "the log shows the final step but ${name}.gro and/or ${name}.edr are missing")"
            else
                MD_STATE="COMPLETED"
                MD_STATE_REASON="$(L "paso final $last_step de ${target:-?}" "final step $last_step of ${target:-?}")"
            fi
            ;;
    esac
    return 0
}

# Función para verificar y continuar simulaciones existentes
# Códigos de retorno:
#   0 = simulación lista (ya completa, o se reanudó con éxito; mdrun Y energías OK)
#   1 = no hay nada que reanudar: hay que ejecutarla desde el principio
#   2 = FALLÓ (estado incongruente o la reanudación falló). El bucle principal NO la
#       relanza desde grompp, para no sobrescribir el .tpr ni el checkpoint.
#   3 = mdrun está COMPLETO, pero falló la extracción de energías (posprocesamiento)
check_and_continue_simulation() {
    local simulation_folder="$1"
    local simulation_name="$2"
    local mdp_file="$3"

    local current_dir
    current_dir=$(pwd)
    local sim_path="$simulation_folder/$simulation_name"
    local mdp_abs
    mdp_abs=$(resolve_from_root "$(get_mdp_file_path "$mdp_file")")

    classify_md_state "$sim_path" "$simulation_name" "$mdp_abs"

    case "$MD_STATE" in
        NOT_STARTED)
            return 1
            ;;

        FAILED)
            log_message "ERROR" "$(L "Estado inconsistente de $simulation_name: $MD_STATE_REASON. No se toca nada; revisa y, si procede, borra la carpeta $sim_path para empezar de cero." "Inconsistent state of $simulation_name: $MD_STATE_REASON. Nothing is touched; check it and, if appropriate, delete the folder $sim_path to start from scratch.")" "$simulation_folder"
            return 2
            ;;

        COMPLETED)
            if energy_outputs_present "$sim_path" "$simulation_name"; then
                log_message "SUCCESS" "$(L "Simulación $simulation_name ya completada ($MD_STATE_REASON)" "Simulation $simulation_name already completed ($MD_STATE_REASON)")" "$simulation_folder"
                return 0
            fi

            # mdrun YA terminó: NO se repite; solo se re-extraen las energías
            log_message "INFO" "$(L "MD_COMPLETED=yes, ENERGY_EXTRACTION_COMPLETED=no: re-extrayendo energías de $simulation_name" "MD_COMPLETED=yes, ENERGY_EXTRACTION_COMPLETED=no: re-extracting energies of $simulation_name")" "$simulation_folder"
            if ! cd "$sim_path"; then
                log_message "ERROR" "$(L "No se puede cambiar al directorio: $sim_path" "Cannot change to directory: $sim_path")" "$simulation_folder"
                return 2
            fi
            extract_energy_files "$simulation_name"
            local extract_rc=$?
            cd "$current_dir"
            if [ $extract_rc -ne 0 ]; then
                log_message "ERROR" "$(L "Posprocesamiento fallido en $simulation_name: mdrun está completo, solo falló la extracción de energías" "Post-processing failed in $simulation_name: mdrun is complete, only the energy extraction failed")" "$simulation_folder"
                return 3
            fi
            log_message "SUCCESS" "$(L "Energías de $simulation_name re-extraídas" "Energies of $simulation_name re-extracted")" "$simulation_folder"
            return 0
            ;;

        INTERRUPTED)
            log_message "INFO" "$(L "Reiniciando simulación incompleta $simulation_name: $MD_STATE_REASON" "Restarting incomplete simulation $simulation_name: $MD_STATE_REASON")" "$simulation_folder"

            if ! cd "$sim_path"; then
                log_message "ERROR" "$(L "No se puede cambiar al directorio: $sim_path" "Cannot change to directory: $sim_path")" "$simulation_folder"
                return 2
            fi

            # Continuar la MISMA etapa desde su checkpoint si existe (mdrun -cpi)
            local -a resume_args=()
            if [ -f "${simulation_name}.cpt" ]; then
                resume_args=(-cpi "${simulation_name}.cpt")
                log_message "INFO" "$(L "Continuando desde checkpoint existente" "Continuing from the existing checkpoint")" "$simulation_folder"
            else
                log_message "WARNING" "$(L "No se encontró checkpoint, reiniciando mdrun desde el principio" "No checkpoint found, restarting mdrun from the beginning")" "$simulation_folder"
            fi

            local continue_start_time
            continue_start_time=$(date +%s)
            show_individual_simulation_start "$simulation_name" "$simulation_folder" "-"
            log_section_separator "$(L "REINICIO - $simulation_name - CARPETA $simulation_folder" "RESTART - $simulation_name - FOLDER $simulation_folder")"

            run_mdrun_with_progress "$simulation_name" "MDRUN-CONTINUE-${simulation_name}" "$mdp_abs" "${resume_args[@]}"
            local mdrun_exit_code=$?

            local c_elapsed c_time
            c_elapsed=$(( $(date +%s) - continue_start_time ))
            c_time=$(printf "%02d:%02d:%02d" $((c_elapsed / 3600)) $(((c_elapsed % 3600) / 60)) $((c_elapsed % 60)))

            if [ $mdrun_exit_code -ne 0 ]; then
                log_message "ERROR" "$(L "Falló MDRUN al continuar $simulation_name" "MDRUN failed while continuing $simulation_name")" "$simulation_folder"
                show_individual_simulation_end "$simulation_name" "$simulation_folder" "-" "✗ Error" "$c_time"
                cd "$current_dir"
                return 2
            fi

            # Código 0 no basta: el log debe mostrar que se alcanzó el paso final
            classify_md_state "." "$simulation_name" "$mdp_abs"
            if [ "$MD_STATE" != "COMPLETED" ]; then
                log_message "ERROR" "$(L "mdrun devolvió 0 pero $simulation_name no está completa: $MD_STATE_REASON" "mdrun returned 0 but $simulation_name is not complete: $MD_STATE_REASON")" "$simulation_folder"
                show_individual_simulation_end "$simulation_name" "$simulation_folder" "-" "$(L "✗ Incompleta" "✗ Incomplete")" "$c_time"
                cd "$current_dir"
                return 2
            fi
            log_message "INFO" "$(L "MD_COMPLETED=yes para $simulation_name" "MD_COMPLETED=yes for $simulation_name")" "$simulation_folder"

            if ! extract_energy_files "$simulation_name"; then
                log_message "ERROR" "$(L "Posprocesamiento fallido en $simulation_name: mdrun completó, falló la extracción de energías" "Post-processing failed in $simulation_name: mdrun completed, the energy extraction failed")" "$simulation_folder"
                show_individual_simulation_end "$simulation_name" "$simulation_folder" "-" "$(L "✓ mdrun OK · ✗ energías" "✓ mdrun OK · ✗ energies")" "$c_time"
                cd "$current_dir"
                return 3
            fi

            log_message "SUCCESS" "$(L "Simulación $simulation_name completada exitosamente después de reinicio" "Simulation $simulation_name completed successfully after restart")" "$simulation_folder"
            show_individual_simulation_end "$simulation_name" "$simulation_folder" "-" "$(L "✓ Éxito" "✓ Success")" "$c_time"
            cd "$current_dir"
            return 0
            ;;
    esac

    return 1
}

# Función para ejecutar una simulación individual (etapa NUEVA)
# Códigos de retorno: 0 = todo OK · 1 = falló grompp/mdrun (o estado final incompleto)
#                     3 = mdrun OK pero falló gmx energy (posprocesamiento)
run_simulation_from_mdp() {
    local order_number="$1"
    local simulation_folder="$2"
    local reference_path="$3"
    local simulation_name="$4"
    local mdp_file="$5"

    # Guardar directorio actual para regresar después
    local current_dir
    current_dir=$(pwd)

    # MOSTRAR BANNER DE INICIO
    show_individual_simulation_start "$simulation_name" "$simulation_folder" "$order_number"

    # Crear separador de sección en el log
    log_section_separator "$(L "SIMULACIÓN $order_number - $simulation_name - CARPETA $simulation_folder" "SIMULATION $order_number - $simulation_name - FOLDER $simulation_folder")"

    local sim_start_time
    sim_start_time=$(date +%s)

    # Rutas ABSOLUTAS: grompp y mdrun se ejecutan dentro de <carpeta>/<SIM>/
    local coord_rel input_coord input_top mdp_path mdp_abs
    coord_rel=$(get_coordinate_file_path "$reference_path" "$simulation_folder" "$simulation_name")
    input_coord=$(resolve_from_root "$coord_rel")
    input_top="$top"   # El top siempre es el mismo
    mdp_path=$(get_mdp_file_path "$mdp_file")
    mdp_abs=$(resolve_from_root "$mdp_path")

    # Verificar entradas ANTES de crear carpetas
    if [ ! -f "$input_coord" ]; then
        log_message "ERROR" "$(L "No se encuentra archivo de coordenadas: $input_coord" "Coordinate file not found: $input_coord")" "$simulation_folder"
        return 1
    fi
    if [ ! -f "$input_top" ]; then
        log_message "ERROR" "$(L "No se encuentra archivo de topología: $input_top" "Topology file not found: $input_top")" "$simulation_folder"
        return 1
    fi
    if [ ! -f "$mdp_abs" ]; then
        log_message "ERROR" "$(L "No se encuentra archivo MDP: $mdp_abs" "MDP file not found: $mdp_abs")" "$simulation_folder"
        return 1
    fi

    # ---- Estado de la etapa anterior: "-t" SOLO cuando corresponde ----
    # Nueva etapa NVT -> NPT: el .gro guarda coordenadas con precisión limitada; el
    # .cpt conserva posiciones y velocidades en precisión completa. No se usa -cpi
    # (eso es para reanudar la MISMA etapa). Para mínimos (EM) o referencia "Base"
    # no hay estado dinámico que arrastrar.
    local ref_cpt="" cur_integrator ref_dir ref_name ref_integrator gen_vel
    if [ "$reference_path" != "Base" ]; then
        ref_dir="${coord_rel%/*}"
        ref_name="${ref_dir##*/}"
        cur_integrator=$(get_mdp_value "$mdp_abs" integrator)
        [ -n "$cur_integrator" ] || cur_integrator="md"
        ref_integrator=$(tpr_value "$(resolve_from_root "$ref_dir/$ref_name.tpr")" integrator)

        if is_dynamics_integrator "$cur_integrator" && is_dynamics_integrator "$ref_integrator"; then
            if [ -f "$(resolve_from_root "$ref_dir/$ref_name.cpt")" ]; then
                ref_cpt=$(resolve_from_root "$ref_dir/$ref_name.cpt")
                log_message "INFO" "$(L "grompp usará el estado de la etapa anterior (-t $ref_dir/$ref_name.cpt)" "grompp will use the state of the previous stage (-t $ref_dir/$ref_name.cpt)")" "$simulation_folder"
                gen_vel=$(get_mdp_value "$mdp_abs" gen-vel)
                if [ "${gen_vel,,}" = "yes" ]; then
                    log_message "WARNING" "$(L "gen-vel = yes en $mdp_file: grompp regenerará las velocidades y se pierde la continuidad que aporta -t. Revisa el .mdp (gen-vel / continuation)" "gen-vel = yes in $mdp_file: grompp will regenerate the velocities and the continuity provided by -t is lost. Check the .mdp (gen-vel / continuation)")" "$simulation_folder"
                fi
            else
                log_message "WARNING" "$(L "No existe $ref_dir/$ref_name.cpt: la etapa arranca solo desde el .gro (menor precisión, sin velocidades completas)" "$ref_dir/$ref_name.cpt does not exist: the stage starts from the .gro only (lower precision, no full velocities)")" "$simulation_folder"
            fi
        elif [ -z "$ref_integrator" ]; then
            log_message "WARNING" "$(L "No se pudo leer el integrador de $ref_dir/$ref_name.tpr (gmx dump): no se usa -t y la etapa arranca solo desde el .gro" "Could not read the integrator of $ref_dir/$ref_name.tpr (gmx dump): -t is not used and the stage starts from the .gro only")" "$simulation_folder"
        else
            log_message "INFO" "$(L "Sin -t: la etapa anterior ('$ref_integrator') o esta ('$cur_integrator') no es dinámica" "No -t: the previous stage ('$ref_integrator') or this one ('$cur_integrator') is not a dynamics run")" "$simulation_folder"
        fi
    fi

    # Crear directorio de simulación si no existe
    local sim_dir="$simulation_folder/$simulation_name"
    mkdir -p "$sim_dir"

    # Cambiar al directorio de simulación
    if ! cd "$sim_dir"; then
        log_message "ERROR" "$(L "No se puede cambiar al directorio: $sim_dir" "Cannot change to directory: $sim_dir")" "$simulation_folder"
        return 1
    fi

    # Ejecutar grompp (sin -maxwarn salvo autorización explícita)
    if [ -n "$MAXWARN" ]; then
        log_message "WARNING" "$(L "grompp se ejecuta con -maxwarn $MAXWARN autorizado. Motivo: $MAXWARN_REASON" "grompp runs with authorized -maxwarn $MAXWARN. Reason: $MAXWARN_REASON")" "$simulation_folder"
    fi
    run_grompp "$mdp_abs" "$input_coord" "$input_top" "${simulation_name}.tpr" "GROMPP-${simulation_name}" "$ref_cpt"
    if [ $? -ne 0 ]; then
        log_message "ERROR" "$(L "Falló GROMPP para $simulation_name (¿WARNING de grompp? revisa el diagnóstico en el log)" "GROMPP failed for $simulation_name (grompp WARNING? check the diagnostics in the log)")" "$simulation_folder"
        cd "$current_dir"
        return 1
    fi

    # Ejecutar mdrun
    run_mdrun_with_progress "$simulation_name" "MDRUN-${simulation_name}" "$mdp_abs"
    if [ $? -ne 0 ]; then
        log_message "ERROR" "$(L "Falló MDRUN para $simulation_name" "MDRUN failed for $simulation_name")" "$simulation_folder"
        cd "$current_dir"
        return 1
    fi

    # Código 0 no basta: el log debe mostrar que se alcanzó el paso final
    classify_md_state "." "$simulation_name" "$mdp_abs"
    if [ "$MD_STATE" != "COMPLETED" ]; then
        log_message "ERROR" "$(L "mdrun devolvió 0 pero $simulation_name no está completa: $MD_STATE_REASON" "mdrun returned 0 but $simulation_name is not complete: $MD_STATE_REASON")" "$simulation_folder"
        cd "$current_dir"
        return 1
    fi
    log_message "INFO" "$(L "MD_COMPLETED=yes para $simulation_name" "MD_COMPLETED=yes for $simulation_name")" "$simulation_folder"

    # Extraer energías: su fallo es de POSPROCESAMIENTO, no de mdrun
    local post_rc=0
    if ! extract_energy_files "$simulation_name"; then
        post_rc=3
        log_message "ERROR" "$(L "Posprocesamiento fallido en $simulation_name: mdrun completó, falló la extracción de energías (ENERGY_EXTRACTION_COMPLETED=no)" "Post-processing failed in $simulation_name: mdrun completed, the energy extraction failed (ENERGY_EXTRACTION_COMPLETED=no)")" "$simulation_folder"
    fi

    # Volver al directorio original
    cd "$current_dir"

    # CALCULAR TIEMPO Y MOSTRAR BANNER DE FINAL
    local sim_execution_time=$(( $(date +%s) - sim_start_time ))
    local sim_formatted_time
    sim_formatted_time=$(printf "%02d:%02d:%02d" $((sim_execution_time / 3600)) $(((sim_execution_time % 3600) / 60)) $((sim_execution_time % 60)))

    if [ $post_rc -eq 0 ]; then
        show_individual_simulation_end "$simulation_name" "$simulation_folder" "$order_number" "$(L "✓ Éxito" "✓ Success")" "$sim_formatted_time"
    else
        show_individual_simulation_end "$simulation_name" "$simulation_folder" "$order_number" "$(L "✓ mdrun OK · ✗ energías" "✓ mdrun OK · ✗ energies")" "$sim_formatted_time"
    fi
    return $post_rc
}

# ==========================================
#  DEPENDENCIAS ENTRE ETAPAS
# ==========================================
declare -A SIM_STATUS=()   # "carpeta/SIM" -> ok | postproc_failed | failed | blocked
declare -A QUEUED=()       # "carpeta/SIM" -> 1 (simulaciones de esta cola)
DEP_REASON=""

# ¿Está disponible la etapa de la que depende esta simulación?
#   $1 = referencia (Base | SIM | carpeta_SIM), $2 = carpeta, $3 = nombre
# La etapa anterior con mdrun completo pero energías fallidas SÍ sirve (.gro/.cpt válidos).
dependency_check() {
    local reference="$1" folder="$2" name="$3"
    local coord ref_key
    DEP_REASON=""
    [ "$reference" = "Base" ] && return 0

    coord=$(get_coordinate_file_path "$reference" "$folder" "$name")
    ref_key="${coord%/*}"

    case "${SIM_STATUS[$ref_key]:-}" in
        ok|postproc_failed) return 0 ;;
        failed|blocked)
            DEP_REASON="$(L "la etapa de la que depende ($ref_key) falló o quedó bloqueada" "the stage it depends on ($ref_key) failed or was blocked")"
            return 1
            ;;
    esac

    if [ -n "${QUEUED[$ref_key]:-}" ]; then
        DEP_REASON="$(L "la referencia $ref_key está en la cola pero aún no se procesó (revisa la numeración de los .mdp)" "reference $ref_key is in the queue but has not been processed yet (check the numbering of the .mdp files)")"
        return 1
    fi

    # Referencia externa a esta cola: debe estar COMPLETADA en disco
    classify_md_state "$ref_key" "${ref_key##*/}"
    if [ "$MD_STATE" = "COMPLETED" ]; then
        return 0
    fi
    DEP_REASON="$(L "la referencia $ref_key no está completada en disco (estado: $MD_STATE${MD_STATE_REASON:+ — $MD_STATE_REASON})" "reference $ref_key is not completed on disk (state: $MD_STATE${MD_STATE_REASON:+ — $MD_STATE_REASON})")"
    return 1
}

# ==========================================
#  MODO EXTENSIÓN (--extend): ampliar una simulación YA COMPLETADA
#  Crear etapa nueva  -> grompp (-t)         [flujo normal de la cola]
#  Reanudar la misma  -> mdrun -cpi          [flujo normal de la cola]
#  Ampliar producción -> convert-tpr -extend + mdrun -cpi   [este modo]
#  Se hacen copias de seguridad con marca de tiempo del .tpr y del .cpt originales.
# ==========================================
run_extend_mode() {
    local target="${EXTEND_TARGET%/}"
    local name="${target##*/}"
    local sim_dir tpr cpt ts integrator new_nsteps current_dir

    current_dir=$(pwd)
    sim_dir=$(resolve_from_root "$target")
    tpr="$sim_dir/$name.tpr"
    cpt="$sim_dir/$name.cpt"

    SIMULATION_START_TIME=$(date +%s)
    LOG_FILE="$ROOT_DIR/simulation_log_extend_$(date +%Y.%m.%d_%H.%M.%S).log"
    : > "$LOG_FILE"

    log_message "INFO" "$(L "Modo extensión: $target (+$EXTEND_PS ps)" "Extension mode: $target (+$EXTEND_PS ps)")"
    log_message "INFO" "GROMACS: $GMX_EXE ($GMX_INFO)"

    if [ ! -f "$tpr" ]; then
        log_message "ERROR" "$(L "No existe $tpr" "$tpr does not exist")"
        return 1
    fi
    if [ ! -f "$cpt" ]; then
        log_message "ERROR" "$(L "No existe el checkpoint $cpt: sin él no se puede continuar la trayectoria" "Checkpoint $cpt does not exist: without it the trajectory cannot be continued")"
        return 1
    fi

    integrator=$(tpr_value "$tpr" integrator)
    if ! is_dynamics_integrator "$integrator"; then
        log_message "ERROR" "$(L "Solo se extienden simulaciones dinámicas (integrador del .tpr: '${integrator:-?}')" "Only dynamics simulations can be extended (.tpr integrator: '${integrator:-?}')")"
        return 1
    fi

    classify_md_state "$sim_dir" "$name"
    if [ "$MD_STATE" != "COMPLETED" ]; then
        log_message "ERROR" "$(L "Solo se extiende una simulación COMPLETADA (estado: $MD_STATE — $MD_STATE_REASON). Si está interrumpida, reanúdala con ./run.sh (sin --extend)." "Only a COMPLETED simulation can be extended (state: $MD_STATE — $MD_STATE_REASON). If it was interrupted, resume it with ./run.sh (without --extend).")"
        return 1
    fi

    ts=$(date +%Y%m%d_%H%M%S)
    if ! cp -p "$tpr" "$sim_dir/$name.pre-extend_$ts.tpr" || ! cp -p "$cpt" "$sim_dir/$name.pre-extend_$ts.cpt"; then
        log_message "ERROR" "$(L "No se pudieron crear las copias de seguridad; no se modifica nada" "The backups could not be created; nothing is modified")"
        return 1
    fi
    log_message "INFO" "$(L "Copias de seguridad: $name.pre-extend_$ts.tpr y $name.pre-extend_$ts.cpt" "Backups: $name.pre-extend_$ts.tpr and $name.pre-extend_$ts.cpt")"

    # convert-tpr escribe a un archivo temporal; el .tpr solo se reemplaza si salió bien
    if ! execute_gromacs_command "CONVERT-TPR-${name}" false "" \
            "$GMX_EXE" convert-tpr -s "$tpr" -extend "$EXTEND_PS" -o "$sim_dir/$name.extend_tmp.tpr"; then
        log_message "ERROR" "$(L "Falló gmx convert-tpr; el .tpr original no se modificó" "gmx convert-tpr failed; the original .tpr was not modified")"
        rm -f "$sim_dir/$name.extend_tmp.tpr"
        return 1
    fi
    mv -f "$sim_dir/$name.extend_tmp.tpr" "$tpr" || { log_message "ERROR" "$(L "No se pudo reemplazar $tpr" "Could not replace $tpr")"; return 1; }
    echo "$ts extend_ps=$EXTEND_PS" >> "$sim_dir/$name.extended"

    new_nsteps=$(tpr_value "$tpr" nsteps)
    log_message "INFO" "$(L "Nuevo nsteps del .tpr: ${new_nsteps:-?}" "New nsteps of the .tpr: ${new_nsteps:-?}")"

    if ! cd "$sim_dir"; then
        log_message "ERROR" "$(L "No se puede cambiar al directorio: $sim_dir" "Cannot change to directory: $sim_dir")"
        return 1
    fi

    PROGRESS_NSTEPS="$new_nsteps"
    PROGRESS_INTEGRATOR="$integrator"
    log_section_separator "$(L "EXTENSIÓN - $name - +$EXTEND_PS ps" "EXTENSION - $name - +$EXTEND_PS ps")"
    run_mdrun_with_progress "$name" "MDRUN-EXTEND-${name}" "" -cpi "${name}.cpt"
    local mdrun_rc=$?
    PROGRESS_NSTEPS=""
    PROGRESS_INTEGRATOR=""

    if [ $mdrun_rc -ne 0 ]; then
        log_message "ERROR" "$(L "Falló mdrun durante la extensión de $name. El .tpr ya está extendido: puedes reanudar con ./run.sh (usa el .cpt)." "mdrun failed during the extension of $name. The .tpr is already extended: you can resume with ./run.sh (it uses the .cpt).")"
        cd "$current_dir"
        return 1
    fi

    classify_md_state "." "$name"
    if [ "$MD_STATE" != "COMPLETED" ]; then
        log_message "ERROR" "$(L "mdrun devolvió 0 pero la extensión de $name no está completa: $MD_STATE_REASON" "mdrun returned 0 but the extension of $name is not complete: $MD_STATE_REASON")"
        cd "$current_dir"
        return 1
    fi
    log_message "INFO" "$(L "MD_COMPLETED=yes (extensión de $name)" "MD_COMPLETED=yes (extension of $name)")"

    if ! extract_energy_files "$name"; then
        log_message "ERROR" "$(L "La extensión terminó, pero falló la extracción de energías de $name (ENERGY_EXTRACTION_COMPLETED=no)" "The extension finished, but the energy extraction of $name failed (ENERGY_EXTRACTION_COMPLETED=no)")"
        cd "$current_dir"
        return 3
    fi
    cd "$current_dir"
    log_message "SUCCESS" "$(L "Simulación $name extendida +$EXTEND_PS ps" "Simulation $name extended by +$EXTEND_PS ps")"
    return 0
}

# ==========================================
#              BUCLE PRINCIPAL
# ==========================================

# Modo extensión: no procesa la cola
if [ -n "$EXTEND_TARGET" ]; then
    run_extend_mode
    ext_rc=$?
    case $ext_rc in
        0) exit 0 ;;
        3) exit 2 ;;
        *) exit 1 ;;
    esac
fi

# Iniciar logging
show_simulation_start_banner

# Mostrar información de archivos base detectados
log_message "INFO" "$(L "Usando archivos base:" "Using base files:")"
log_message "INFO" "  TOP: $top"
log_message "INFO" "  GRO: $init_gro"
log_message "INFO" "GROMACS: $GMX_EXE ($GMX_INFO)"
[ "${#MDRUN_LAUNCHER_ARR[@]}" -gt 0 ] && log_message "INFO" "$(L "Launcher mdrun: ${MDRUN_LAUNCHER_ARR[*]}" "mdrun launcher: ${MDRUN_LAUNCHER_ARR[*]}")"
log_message "INFO" "$(L "Flags mdrun: ${MDRUN_DEFAULT_ARGS[*]} ${MDRUN_USER_ARGS[*]:-(sin flags adicionales)}" "mdrun flags: ${MDRUN_DEFAULT_ARGS[*]} ${MDRUN_USER_ARGS[*]:-(no extra flags)}")"
if [ -n "$MAXWARN" ]; then
    log_message "WARNING" "$(L "grompp con -maxwarn $MAXWARN autorizado. Motivo: $MAXWARN_REASON" "grompp with authorized -maxwarn $MAXWARN. Reason: $MAXWARN_REASON")"
else
    log_message "INFO" "$(L "grompp sin -maxwarn: cualquier WARNING detiene la etapa" "grompp without -maxwarn: any WARNING stops the stage")"
fi
$STOP_ON_ERROR && log_message "INFO" "$(L "--stop-on-error: la cola se detiene ante el primer fallo" "--stop-on-error: the queue stops at the first failure")"

# Buscar y procesar todos los archivos MDP
log_message "INFO" "$(L "Buscando archivos MDP en carpeta MDPs" "Looking for MDP files in folder MDPs")"

# Verificar que existe la carpeta MDPs
if [ ! -d "MDPs" ]; then
    log_message "ERROR" "$(L "No se encuentra la carpeta MDPs" "Folder MDPs not found")"
    exit 1
fi

# Leer la lista de MDPs UNA sola vez (para conocer el total y no depender de stdin)
mapfile -t MDP_LIST < <(find_and_sort_mdps "MDPs")
TOTAL_SIMULATIONS=${#MDP_LIST[@]}
log_message "INFO" "$(L "Total de simulaciones detectadas: $TOTAL_SIMULATIONS" "Total simulations detected: $TOTAL_SIMULATIONS")"

# Registrar qué simulaciones pertenecen a la cola (para validar dependencias)
for entry in "${MDP_LIST[@]}"; do
    IFS='|' read -r _o q_folder _r q_name _m <<< "$entry"
    QUEUED["$q_folder/$q_name"]=1
done

queue_aborted=false

# Procesar archivos MDP en el orden correcto según numeración
for entry in "${MDP_LIST[@]}"; do
    IFS='|' read -r order_number simulation_folder reference simulation_name mdp_file <<< "$entry"
    sim_key="$simulation_folder/$simulation_name"

    CURRENT_SIM=$((attempted_count + 1))

    # Registrar progreso
    log_message "PROGRESS" "$(L "Procesando [$order_number] ($CURRENT_SIM/$TOTAL_SIMULATIONS): $simulation_folder - $simulation_name (Referencia: $reference)" "Processing [$order_number] ($CURRENT_SIM/$TOTAL_SIMULATIONS): $simulation_folder - $simulation_name (Reference: $reference)")"

    # Dependencias: no se usan resultados faltantes o no validados de otra etapa
    if ! dependency_check "$reference" "$simulation_folder" "$simulation_name"; then
        log_message "ERROR" "$(L "Simulación $simulation_name BLOQUEADA: $DEP_REASON" "Simulation $simulation_name BLOCKED: $DEP_REASON")" "$simulation_folder"
        SIM_STATUS["$sim_key"]="blocked"
        blocked_count=$((blocked_count + 1))
        attempted_count=$((attempted_count + 1))
        report_queue_status
        continue
    fi

    # Verificar si ya existe (completa, reanudable o inconsistente)
    check_and_continue_simulation "$simulation_folder" "$simulation_name" "$mdp_file"
    check_rc=$?

    case $check_rc in
        0)  # Ya completa, o reanudada con éxito
            SIM_STATUS["$sim_key"]="ok"
            processed_count=$((processed_count + 1))
            ;;
        3)  # mdrun completo, falló gmx energy: las etapas siguientes pueden continuar
            SIM_STATUS["$sim_key"]="postproc_failed"
            postproc_count=$((postproc_count + 1))
            ;;
        2)  # Estado inconsistente o reanudación fallida: no se relanza desde cero
            log_message "ERROR" "$(L "No se pudo reanudar/completar $simulation_name; no se relanza desde cero para no sobrescribir .tpr/.cpt. Revisa el log; para empezar de cero borra la carpeta $simulation_folder/$simulation_name" "Could not resume/complete $simulation_name; it is not restarted from scratch so that .tpr/.cpt are not overwritten. Check the log; to start from scratch delete the folder $simulation_folder/$simulation_name")" "$simulation_folder"
            SIM_STATUS["$sim_key"]="failed"
            error_count=$((error_count + 1))
            ;;
        *)  # No existía: ejecutar nueva simulación
            run_simulation_from_mdp "$order_number" "$simulation_folder" "$reference" "$simulation_name" "$mdp_file"
            run_rc=$?
            case $run_rc in
                0)
                    log_message "SUCCESS" "$(L "Simulación $simulation_name completada exitosamente" "Simulation $simulation_name completed successfully")" "$simulation_folder"
                    SIM_STATUS["$sim_key"]="ok"
                    processed_count=$((processed_count + 1))
                    ;;
                3)
                    log_message "ERROR" "$(L "Simulación $simulation_name: mdrun OK, posprocesamiento fallido" "Simulation $simulation_name: mdrun OK, post-processing failed")" "$simulation_folder"
                    SIM_STATUS["$sim_key"]="postproc_failed"
                    postproc_count=$((postproc_count + 1))
                    ;;
                *)
                    log_message "ERROR" "$(L "Falló la simulación $simulation_name" "Simulation $simulation_name failed")" "$simulation_folder"
                    SIM_STATUS["$sim_key"]="failed"
                    error_count=$((error_count + 1))
                    ;;
            esac
            ;;
    esac

    attempted_count=$((attempted_count + 1))
    report_queue_status

    if $STOP_ON_ERROR && [ "${SIM_STATUS[$sim_key]}" = "failed" ]; then
        remaining=$((TOTAL_SIMULATIONS - attempted_count))
        log_message "ERROR" "$(L "--stop-on-error: se detiene la cola tras el fallo de $simulation_name ($remaining simulaciones sin ejecutar)" "--stop-on-error: the queue stops after the failure of $simulation_name ($remaining simulations not run)")"
        blocked_count=$((blocked_count + remaining))
        queue_aborted=true
        break
    fi
done

# Registrar resumen final
if $queue_aborted; then
    final_status="$(L "Detenida por error" "Stopped by error")"
else
    final_status="$(L "Completado" "Completed")"
fi
log_summary "$processed_count" "$error_count" "$warning_count" "$final_status" "$postproc_count" "$blocked_count"

# Código de salida global: otro programa o planificador debe poder detectar el fallo
if (( error_count > 0 || blocked_count > 0 )); then
    exit 1
fi
if (( postproc_count > 0 )); then
    exit 2
fi
exit 0
