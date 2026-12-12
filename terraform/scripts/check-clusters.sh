#!/usr/bin/env bash
# Vérifie les dossiers terraform/clusters/ avant tout plan (job detect) et en
# CI sur les PR :
#   - nom <org>-<env> (env = prod, staging ou dev) ;
#   - un seul fichier, cluster.tfvars ;
#   - subnet_index présent, entier, dans la plage réseau (network.tfvars) et
#     UNIQUE entre clusters (deux clusters sur la même sous-plage = mêmes IP
#     et mêmes VMID).
# Affiche « <cluster> <subnet_index> » par cluster ; exit 1 au premier
# problème trouvé (tous sont listés avant de sortir).
#
# Usage : check-clusters.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)" # terraform/
net="${root}/network.tfvars"

read_num() { # read_num <fichier> <variable>
  sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*(-?[0-9]+).*/\1/p" "$1" | head -1
}

range_start="$(read_num "${net}" network_range_start)"
range_end="$(read_num "${net}" network_range_end)"
subnet_size="$(read_num "${net}" subnet_size)"
max_index=$(( (range_end - range_start + 1) / subnet_size - 1 ))

errors=0
err() { echo "::error::$*" >&2; errors=$((errors + 1)); }

declare -A owner=()
for d in "${root}"/clusters/*/; do
  cluster="$(basename "${d}")"
  [[ "${cluster}" == "_template" ]] && continue

  if [[ ! "${cluster}" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?-(prod|staging|dev)$ ]]; then
    err "clusters/${cluster} : nom invalide (attendu <org>-<env>, env = prod, staging ou dev)."
    continue
  fi
  if [[ ! -f "${d}/cluster.tfvars" ]]; then
    err "clusters/${cluster} : cluster.tfvars manquant."
    continue
  fi
  extra="$(find "${d}" -mindepth 1 -maxdepth 1 ! -name cluster.tfvars ! -name '.terraform*' -printf '%f ' )"
  [[ -z "${extra}" ]] || err "clusters/${cluster} : fichiers en trop (${extra% }) — seul cluster.tfvars est lu, le code est dans terraform/stack/."

  idx="$(read_num "${d}/cluster.tfvars" subnet_index)"
  if [[ -z "${idx}" ]]; then
    err "clusters/${cluster} : subnet_index absent de cluster.tfvars."
    continue
  fi
  if (( idx < 0 || idx > max_index )); then
    err "clusters/${cluster} : subnet_index=${idx} hors plage (0 à ${max_index} avec network.tfvars)."
    continue
  fi
  if [[ -n "${owner[${idx}]:-}" ]]; then
    err "subnet_index=${idx} pris deux fois : ${owner[${idx}]} et ${cluster} (mêmes IP et VMID)."
    continue
  fi
  owner[${idx}]="${cluster}"
  echo "${cluster} ${idx}"
done

if (( errors > 0 )); then
  echo "check-clusters.sh : ${errors} problème(s)." >&2
  exit 1
fi
