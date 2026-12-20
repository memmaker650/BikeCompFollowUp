#!/usr/bin/env bash
# Genera el paquete de código fuente versionado de BikeCompFollowUp en dist/.
#
# Uso:
#   ./build.sh v1.2.0               -> dist/BikeCompFollowUp-1.2.0.tar.gz, .zip y .sha256
#   ./build.sh                      -> versión calculada con git (git describe)
#   GIT_REF=v1.0 ./build.sh v1.0    -> empaqueta el código tal como estaba en ese tag
#
# Solo se empaquetan ficheros guardados en git: los cambios sin commit NO entran.
# Lo usan los workflows de .github/workflows/, pero también funciona a mano.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

# ============================ Configuración ==================================
NAME="BikeCompFollowUp"
# Qué entra en el paquete ("." = todo lo que está en git).
INCLUDE=(.)
# Qué se excluye (rutas o patrones glob).
EXCLUDE=('bikecompfollowapp/tests/**' 'bikecompfollowapp/log/**')
# Carpetas vacías que la aplicación necesita al arrancar.
MKDIRS=()
# Nombre de la carpeta dentro del paquete (vacío = NAME-VERSION).
TOPDIR=""
# Lanzador ejecutar.sh: qué instala la primera vez, desde dónde y qué ejecuta.
PIP_ARGS="briefcase"
RUN_DIR="bikecompfollowapp"
RUN_CMD="briefcase dev"
RUN_PYTHON="python3.11"
# Exclusiones comunes a todos los proyectos.
EXCLUDE+=("**/__pycache__/**" "**/*.pyc" "**/.DS_Store" "**/*.log" ".idea/**" ".github/**")
# =============================================================================

GIT_REF="${GIT_REF:-HEAD}"
PYTHON="${PYTHON:-python3}"

# --- Versión -------------------------------------------------------------------
VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  VERSION="$(git describe --tags --always "$GIT_REF" 2>/dev/null || echo "dev")"
fi
VERSION="${VERSION#v}"   # v1.2.0 -> 1.2.0
if [[ ! "$VERSION" =~ ^[0-9A-Za-z._-]+$ ]]; then
  echo "Versión no válida: '$VERSION'" >&2
  exit 1
fi
if ! git rev-parse -q --verify "$GIT_REF^{commit}" >/dev/null; then
  echo "No existe en git: '$GIT_REF'" >&2
  exit 1
fi
PKG="$NAME-$VERSION"
TOP="${TOPDIR:-$PKG}"
echo "Construyendo $PKG (desde $GIT_REF = $(git rev-parse --short "$GIT_REF^{commit}"))"

# --- Extraer los ficheros desde git ---------------------------------------------
PATHS=()
for p in "${INCLUDE[@]}"; do
  if [[ "$p" == "." ]] || git cat-file -e "$GIT_REF:$p" 2>/dev/null; then
    PATHS+=("$p")
  else
    echo "  Aviso: '$p' no existe en $GIT_REF, se omite."
  fi
done
for e in "${EXCLUDE[@]}"; do PATHS+=(":(exclude,glob)$e"); done

OUT="${OUT_DIR:-$DIR/dist}"   # OUT_DIR permite elegir otra carpeta de salida
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$OUT"

git archive --format=tar --prefix="$TOP/" "$GIT_REF" -- "${PATHS[@]}" | tar -x -C "$STAGE"
for d in ${MKDIRS[@]+"${MKDIRS[@]}"}; do mkdir -p "$STAGE/$TOP/$d"; done

# --- Comprobación: todo el Python compila ---------------------------------------
"$PYTHON" -W ignore -m compileall -q "$STAGE/$TOP" >/dev/null
find "$STAGE/$TOP" -name "__pycache__" -type d -prune -exec rm -rf {} +

# --- Ficheros extra del paquete ---------------------------------------------------
echo "$VERSION" > "$STAGE/$TOP/VERSION"
{
  echo '#!/usr/bin/env bash'
  echo "# Arranca $NAME. La primera vez crea un entorno virtual (.venv) e instala las dependencias."
  echo 'set -euo pipefail'
  printf 'PIP_ARGS=%q\nRUN_DIR=%q\nRUN_CMD=%q\nPY="${PYTHON:-%s}"\n' "$PIP_ARGS" "$RUN_DIR" "$RUN_CMD" "$RUN_PYTHON"
  cat <<'EOF'
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
if [[ ! -x .venv/bin/python ]]; then
  echo "Primera ejecución: instalando dependencias con $PY ..."
  "$PY" -m venv .venv
  .venv/bin/python -m pip install -q --upgrade pip
  # shellcheck disable=SC2086
  .venv/bin/python -m pip install -q $PIP_ARGS
fi
export PATH="$ROOT/.venv/bin:$PATH"
cd "$ROOT/$RUN_DIR"
# shellcheck disable=SC2086
exec $RUN_CMD
EOF
} > "$STAGE/$TOP/ejecutar.sh"
chmod +x "$STAGE/$TOP/ejecutar.sh"

# --- Empaquetado -------------------------------------------------------------------
export COPYFILE_DISABLE=1   # sin ficheros ._* de macOS dentro del tar
rm -f "$OUT/$PKG.tar.gz" "$OUT/$PKG.zip" "$OUT/$PKG.sha256"
tar -czf "$OUT/$PKG.tar.gz" -C "$STAGE" "$TOP"
(cd "$STAGE" && zip -qrX "$OUT/$PKG.zip" "$TOP")
(cd "$OUT" && shasum -a 256 "$PKG.tar.gz" "$PKG.zip" > "$PKG.sha256")

echo "Paquetes generados:"
ls -lh "$OUT/$PKG".*
