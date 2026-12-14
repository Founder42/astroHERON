#!/usr/bin/env bash
#==============================================================================
# Script: rgs_inst_bkg.sh
# Version: 2.0.0 (Unified Industrial CLI)
# Author: Fangzheng Shi & Logos
# Description: XMM-Newton RGS Pipeline - Instrumental Background Spectrum Generation
#==============================================================================

set -eo pipefail

# ---------------------------------------------------------
# Default values & color formatting
# ---------------------------------------------------------
OBS_IDS=""
IN_DIR=""
CUSTOM_NAME=""
ORDER="1"
PDISTINCL="90"
CCF_PATH="${SAS_CCFPATH:-}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# ---------------------------------------------------------
# Usage Documentation
# ---------------------------------------------------------
usage() {
    cat << EOF
Usage: $(basename "$0") -o <OBSID> -i <DATA_DIR> [options]

Mandatory Arguments:
  -o <OBSID>       Observation ID (single ID or comma-separated list, e.g. "0084030101,0900170101")
  -i <DATA_DIR>    Root directory containing raw/processing ODF observation data

Optional Arguments:
  -s <NAME>        User-customized label inserted in output filename:
                   {OBSID}_{NAME}_o{ORDER}_rgs{1|2}_instbkg.fits (omitted if not set)
  -O <ORDER>       Spectral dispersion order: 1 or 2 (default: 1; note uppercase -O vs lowercase -o)
  -p <PDISTINCL>   Percentage of cross-dispersion PSF included (0, 100] (default: 90)
  -c <CCF_PATH>    Path to SAS CCF calibration directory (default: \$SAS_CCFPATH)
  -h               Display this help manual and exit

Examples:
  # 1. Standard execution (order=1, pdistincl=90) with custom label
  $(basename "$0") -o 0084030101 -i /Volumes/Pegasus/LLAGN_archive/M104/XMM -s M104

  # 2. Custom spectral order 2, pdistincl=95, and explicit CCF directory (no custom label)
  $(basename "$0") -o 0900170101 -i /Volumes/Pegasus/LLAGN_archive/M104/XMM \\
                   -O 2 -p 95 -c /Users/fangzheng42/Program/SAS/ccf

  # 3. Batch processing multiple ObsIDs (comma-separated list)
  $(basename "$0") -o "0084030101,0900170101" -i /Volumes/Pegasus/LLAGN_archive/M104/XMM -s M104
EOF
    exit "${1:-0}"
}

# ---------------------------------------------------------
# Helper: Positive percentage validation in (0, 100]
# ---------------------------------------------------------
is_valid_pdistincl() {
    [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]] && awk -v p="$1" 'BEGIN { exit !(p > 0 && p <= 100) }'
}

# ---------------------------------------------------------
# CLI Argument Parsing
# ---------------------------------------------------------
while getopts ":o:i:s:O:p:c:h" opt; do
    case "${opt}" in
        o) OBS_IDS="${OPTARG}" ;;
        i) IN_DIR="${OPTARG}" ;;
        s) CUSTOM_NAME="${OPTARG}" ;;
        O) ORDER="${OPTARG}" ;;
        p) PDISTINCL="${OPTARG}" ;;
        c) CCF_PATH="${OPTARG}" ;;
        h) usage 0 ;;
        \?) echo -e "${RED}[ERROR] Invalid option: -${OPTARG}${NC}" >&2; usage 1 ;;
        :)  echo -e "${RED}[ERROR] Option -${OPTARG} requires an argument.${NC}" >&2; usage 1 ;;
    esac
done

# ---------------------------------------------------------
# Defensive Sanity Checks
# ---------------------------------------------------------
if [ -z "${OBS_IDS}" ] || [ -z "${IN_DIR}" ]; then
    echo -e "${RED}[ERROR] Missing mandatory arguments (-o, -i).${NC}" >&2
    usage 1
fi

if [ ! -d "${IN_DIR}" ]; then
    echo -e "${RED}[ERROR] Specified data root directory does not exist: '${IN_DIR}'${NC}" >&2
    exit 1
fi
IN_DIR="$(cd "${IN_DIR}" && pwd)"

if [[ ! "${ORDER}" =~ ^[12]$ ]]; then
    echo -e "${RED}[ERROR] Spectral order (-O) must be 1 or 2: '${ORDER}'${NC}" >&2
    exit 1
fi

if ! is_valid_pdistincl "${PDISTINCL}"; then
    echo -e "${RED}[ERROR] pdistincl (-p) must be a number in (0, 100]: '${PDISTINCL}'${NC}" >&2
    exit 1
fi

if [ -n "${CUSTOM_NAME}" ] && [[ "${CUSTOM_NAME}" == *"/"* ]]; then
    echo -e "${RED}[ERROR] Custom name (-s) must not contain '/': '${CUSTOM_NAME}'${NC}" >&2
    exit 1
fi

if [ -z "${CCF_PATH}" ] || [ ! -d "${CCF_PATH}" ]; then
    echo -e "${RED}[ERROR] SAS CCF calibration directory is invalid or not set: '${CCF_PATH}'. Specify via -c or export SAS_CCFPATH.${NC}" >&2
    exit 1
fi
CCF_PATH="$(cd "${CCF_PATH}" && pwd)"

# Verify SAS tool exists in PATH
if ! command -v rgsbkgmodel >/dev/null 2>&1; then
    echo -e "${RED}[ERROR] SAS tool 'rgsbkgmodel' not found in PATH. Please initialize SAS environment before running.${NC}" >&2
    exit 1
fi

export SAS_CCFPATH="${CCF_PATH}"

# ---------------------------------------------------------
# Parse ObsID(s)
# ---------------------------------------------------------
IFS=',' read -r -a RAW_OBS_ARRAY <<< "${OBS_IDS}"
OBS_ARRAY=()
for x in "${RAW_OBS_ARRAY[@]}"; do
    clean_id=$(printf '%s' "${x}" | tr -d '[:space:]' | sed "s/$(printf '\xc2\xa0')//g")
    [ -n "${clean_id}" ] && OBS_ARRAY+=("${clean_id}")
done

if [ "${#OBS_ARRAY[@]}" -eq 0 ]; then
    echo -e "${RED}[ERROR] No valid ObsIDs parsed from '${OBS_IDS}'.${NC}" >&2
    exit 1
fi

# ---------------------------------------------------------
# Process ObsID(s)
# ---------------------------------------------------------
for obsid in "${OBS_ARRAY[@]}"; do
    [ -n "${obsid}" ] || continue
    echo -e "\n${BLUE}=================================================================${NC}"
    echo -e "${BLUE}  Starting RGS Instrumental Background Generation for ObsID: ${obsid}${NC}"
    echo -e "${BLUE}=================================================================${NC}"

    # Locate Target Data Directory
    if [ -d "${IN_DIR}/${obsid}" ]; then
        WORK_DIR="${IN_DIR}/${obsid}"
    elif [ -d "${IN_DIR}" ] && [[ "$(basename "${IN_DIR}")" == "${obsid}" ]]; then
        WORK_DIR="${IN_DIR}"
    else
        echo -e "${RED}[ERROR] Could not locate directory for ObsID '${obsid}' under '${IN_DIR}'.${NC}" >&2
        exit 1
    fi

    echo -e "${GREEN}[INFO] Working Directory  : ${WORK_DIR}${NC}"
    echo -e "${GREEN}[INFO] Custom Name        : ${CUSTOM_NAME:-<none>}${NC}"
    echo -e "${GREEN}[INFO] Spectral Order     : ${ORDER}${NC}"
    echo -e "${GREEN}[INFO] PSF Inclusion (%)  : ${PDISTINCL}${NC}"
    echo -e "${GREEN}[INFO] SAS CCF Path       : ${SAS_CCFPATH}${NC}"

    cd "${WORK_DIR}"

    # 1. Environment & Calibration Setup
    if [ ! -f "ccf.cif" ]; then
        echo -e "${RED}[ERROR] 'ccf.cif' not found in $(pwd). Please run Step 1 (rgs_extract_step1.sh) first.${NC}" >&2
        exit 1
    fi
    export SAS_CCF="$(pwd)/ccf.cif"

    SUM_FILE="$(ls *SUM.SAS 2>/dev/null | head -n 1 || true)"
    if [ -z "${SUM_FILE}" ]; then
        echo -e "${RED}[ERROR] No '*SUM.SAS' file found in $(pwd). Please run Step 1 (rgs_extract_step1.sh) first.${NC}" >&2
        exit 1
    fi
    export SAS_ODF="$(pwd)/${SUM_FILE}"

    echo -e "${GREEN}[INFO] SAS_CCF set to     : ${SAS_CCF}${NC}"
    echo -e "${GREEN}[INFO] SAS_ODF set to     : ${SAS_ODF}${NC}"

    # 2. Construct Output Prefix
    if [ -n "${CUSTOM_NAME}" ]; then
        OUT_PREFIX="${obsid}_${CUSTOM_NAME}_o${ORDER}"
    else
        OUT_PREFIX="${obsid}_o${ORDER}"
    fi

    # 3. Locate *EVENLI* Event Lists & Run rgsbkgmodel
    GEN_BKGS=()
    FOUND_RGS1=false
    FOUND_RGS2=false
    FOUND_U_EVENTS=false

    # 3a. Scheduled ('S') exposures for RGS1 and RGS2
    for inst in 1 2; do
        shopt -s nullglob
        s_files=(*R${inst}S*EVENLI*)
        shopt -u nullglob

        if [ "${#s_files[@]}" -gt 0 ]; then
            [ "${inst}" -eq 1 ] && FOUND_RGS1=true || FOUND_RGS2=true

            if [ "${#s_files[@]}" -eq 1 ]; then
                ev_file="${s_files[0]}"
                out_file="${OUT_PREFIX}_rgs${inst}_instbkg.fits"
                echo -e "${GREEN}[INFO] Running rgsbkgmodel for RGS${inst} (${ev_file}) -> ${out_file}${NC}"
                rgsbkgmodel table="${ev_file}" order="${ORDER}" pdistincl="${PDISTINCL}" backgroundmodelset="${out_file}"
                GEN_BKGS+=("${out_file}")
            else
                idx=1
                for ev_file in "${s_files[@]}"; do
                    exp_id="$(printf '%s' "${ev_file}" | sed -nE 's/.*R[12](S[0-9]{3}).*/\1/p')"
                    if [ -n "${exp_id}" ]; then
                        out_file="${OUT_PREFIX}_rgs${inst}_${exp_id}_instbkg.fits"
                    else
                        out_file="${OUT_PREFIX}_rgs${inst}_S${idx}_instbkg.fits"
                    fi
                    echo -e "${GREEN}[INFO] Running rgsbkgmodel for RGS${inst} (${ev_file}) -> ${out_file}${NC}"
                    rgsbkgmodel table="${ev_file}" order="${ORDER}" pdistincl="${PDISTINCL}" backgroundmodelset="${out_file}"
                    GEN_BKGS+=("${out_file}")
                    idx=$((idx + 1))
                done
            fi
        fi
    done

    # 3b. Unscheduled ('U') exposures if present
    shopt -s nullglob
    u_all=(*R[12]U*EVENLI*)
    shopt -u nullglob

    if [ "${#u_all[@]}" -gt 0 ]; then
        FOUND_U_EVENTS=true
        u_ids="$(printf '%s\n' "${u_all[@]}" | sed -nE 's/.*R[12](U[0-9]{3}).*/\1/p' | sort -u || true)"
        for uid in ${u_ids}; do
            for inst in 1 2; do
                shopt -s nullglob
                u_files=(*R${inst}${uid}*EVENLI*)
                shopt -u nullglob

                for ev_file in "${u_files[@]}"; do
                    [ -f "${ev_file}" ] || continue
                    [ "${inst}" -eq 1 ] && FOUND_RGS1=true || FOUND_RGS2=true
                    out_file="${OUT_PREFIX}_rgs${inst}_${uid}_instbkg.fits"
                    echo -e "${GREEN}[INFO] Running rgsbkgmodel for RGS${inst} Unscheduled ${uid} (${ev_file}) -> ${out_file}${NC}"
                    rgsbkgmodel table="${ev_file}" order="${ORDER}" pdistincl="${PDISTINCL}" backgroundmodelset="${out_file}"
                    GEN_BKGS+=("${out_file}")
                done
            done
        done
    fi

    # 4. Validation & Warnings
    if [ "${#GEN_BKGS[@]}" -eq 0 ]; then
        echo -e "${RED}[ERROR] No RGS event list files (*R[12][SU]*EVENLI*) found in $(pwd).${NC}" >&2
        exit 1
    fi

    if [ "${FOUND_RGS1}" = false ]; then
        echo -e "${YELLOW}[WARNING] No RGS1 (*R1*EVENLI*) event list found for ObsID ${obsid}.${NC}"
    fi
    if [ "${FOUND_RGS2}" = false ]; then
        echo -e "${YELLOW}[WARNING] No RGS2 (*R2*EVENLI*) event list found for ObsID ${obsid}.${NC}"
    fi
    if [ "${FOUND_U_EVENTS}" = true ]; then
        echo -e "\n${YELLOW}[WARNING] Unscheduled ('U') exposure event lists were processed for ObsID ${obsid}.${NC}"
    fi

    # 5. Completion Summary
    echo -e "\n${GREEN}=================================================================${NC}"
    echo -e "${GREEN}  Instrumental Background Generation Completed for ObsID: ${obsid}${NC}"
    echo -e "${GREEN}  Generated files in ${WORK_DIR}:${NC}"
    for bkg_file in "${GEN_BKGS[@]}"; do
        echo -e "${GREEN}    - ${bkg_file}${NC}"
    done
    echo -e "${GREEN}=================================================================${NC}"
done
