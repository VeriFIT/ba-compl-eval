#!/bin/bash

# Wrapper for SimCo (https://github.com/DavidDokoupil/SimCo), a complementation
# tool for transition-based generalized Buchi automata (Python + Spot bindings).
#
# usage: simco-wrap.sh <input-hoa> [--degen] [--check] [<simco-params>]
#   --degen   degeneralize the input with `autfilt -b` before complementing
#             (the SimCo-Degen configuration of the LPAR'26 paper)
#   --check   check the correctness of the complement with autcross against
#             `autfilt --complement` (prints "check: True|False|TO|NA")
#   other parameters are passed to SimCo (--jump, --merge, --postprocess)
#
# Environment:
#   SIMCO_PYTHON  Python interpreter to use (default: python3)
#   SIMCO_DIR     SimCo checkout (default: <this dir>/SimCo)
#
# SimCo is expected to be cloned into bin/SimCo; the short git hash of the
# checkout is used as the tool version.

# Check the number of command-line arguments
if [ \( "$#" -lt 1 \) ] ; then
	echo "usage: ${0} <input-hoa> [--degen] [--check] [<params>]"
	exit 1
fi

ABSOLUTE_SCRIPT_PATH=$(readlink -f "$0")
SCRIPT_DIR=$(dirname "${ABSOLUTE_SCRIPT_PATH}")

INPUT=$1
shift
# preserve argument boundaries and spacing
params=("$@")

# filter out the wrapper-only parameters
simco_params=()
has_check=0
has_degen=0
for p in "${params[@]}"; do
	if [ "$p" == "--check" ]; then
		has_check=1
		continue
	fi
	if [ "$p" == "--degen" ]; then
		has_degen=1
		continue
	fi
	simco_params+=("$p")
done

simco_dir="${SIMCO_DIR:-${SCRIPT_DIR}/SimCo}"
simco_script="${simco_dir}/SimCo/complement.py"
python_exe="${SIMCO_PYTHON:-python3}"

# Spot's Python bindings installed by `make install` with the default prefix
# land in <prefix>/lib/pythonX.Y/site-packages, which is not on the default
# path of Debian/Ubuntu Pythons; add it (derived from the location of autfilt).
autfilt_path=$(command -v autfilt)
if [ -n "${autfilt_path}" ]; then
	spot_prefix=$(dirname "$(dirname "$(readlink -f "${autfilt_path}")")")
	py_ver=$("${python_exe}" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")' 2>/dev/null)
	spot_site="${spot_prefix}/lib/python${py_ver}/site-packages"
	if [ -d "${spot_site}/spot" ]; then
		export PYTHONPATH="${spot_site}${PYTHONPATH:+:${PYTHONPATH}}"
	fi
fi

# version = short git hash of the SimCo checkout
simco_hash=$(git -C "${simco_dir}" rev-parse --short=7 HEAD 2>/dev/null)
simco_str=${simco_hash:-simco}

TMP=$(mktemp)
TMP_IN=""

# make sure pipeline failures are detected
set -o pipefail

if [ "$has_degen" -eq 1 ]; then
	TMP_IN=$(mktemp)
	autfilt -b "${INPUT}" > "${TMP_IN}"
	ret=$?
	if [ ${ret} -ne 0 ]; then
		rm -f "${TMP}" "${TMP_IN}"
		exit ${ret}
	fi
	"${python_exe}" "${simco_script}" "${simco_params[@]}" "${TMP_IN}" > "${TMP}"
else
	"${python_exe}" "${simco_script}" "${simco_params[@]}" "${INPUT}" > "${TMP}"
fi

# capture return code (non-zero, e.g. on Fin acceptance, is reported as an error)
ret=$?

if [ ${ret} -ne 0 ]; then
	rm -f "${TMP}" "${TMP_IN}"
	exit ${ret}
fi

# prefix the States header with the short git hash
cat "${TMP}" | grep "^States:" | sed "s/^States/${simco_str}-states/"

TIMEOUT=100
AUTCROSS_CMD="autcross"

# if --check is specified, check correctness of the complementation using autcross
if [ "$has_check" -eq 1 ]; then
	CHECK_TMP=$(mktemp)

	cat "${INPUT}" | timeout ${TIMEOUT} ${AUTCROSS_CMD} "a=%H; cat ${TMP} > %O" "autfilt --complement %H > %O" > "${CHECK_TMP}" 2>&1

	check_ret=$?
	if [ ${check_ret} -eq 0 ]; then
		CHECK_RESULT="True"
	elif [ ${check_ret} -eq 124 ]; then
		CHECK_RESULT="TO"
	elif grep -q "Too many acceptance sets used." "${CHECK_TMP}"; then
		CHECK_RESULT="NA"
	elif grep -q "both automata accept the infinite word" "${CHECK_TMP}"; then
		CHECK_RESULT="False"
	else
		CHECK_RESULT="NA"
	fi

	rm -f "${CHECK_TMP}"
	echo "check: ${CHECK_RESULT}"
fi

rm -f "${TMP}" "${TMP_IN}"

exit ${ret}
