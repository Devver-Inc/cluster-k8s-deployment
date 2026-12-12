#!/usr/bin/env bash
# Garde-fou avant tout apply : affiche les changements de VM d'un plan
# sauvegardé et refuse toute VM supprimée ou recréée (remplacement = delete +
# create), sauf, avec --allow-worker-removal, la suppression de workers
# (job remove-worker, après leur drain). Jamais de master supprimé ni de VM
# recréée par la pipeline : ça se traite à la main.
#
# Usage : plan-guard.sh <cluster> <fichier_plan> [--allow-worker-removal]
set -euo pipefail

cluster="${1:?Usage: plan-guard.sh <cluster> <fichier_plan> [--allow-worker-removal]}"
plan="${2:?Usage: plan-guard.sh <cluster> <fichier_plan> [--allow-worker-removal]}"
allow_worker_removal="false"
[[ "${3:-}" == "--allow-worker-removal" ]] && allow_worker_removal="true"

json="$(bash "$(dirname "$0")/cluster-tf.sh" "${cluster}" show-json "${plan}")"

echo "Changements des VM (${cluster}) :"
jq -r '.resource_changes[]? | select(.type == "proxmox_virtual_environment_vm")
  | select(.change.actions != ["no-op"])
  | "  \(.address) : \(.change.actions | join("+"))"
    + (if (.change.before.memory // null) != null and (.change.after.memory // null) != null
         and .change.before.memory[0].dedicated != .change.after.memory[0].dedicated
       then " (RAM \(.change.before.memory[0].dedicated) -> \(.change.after.memory[0].dedicated) Mo)" else "" end)' <<<"${json}"

# Refusé : toute action delete, sauf la suppression simple (["delete"]) d'un
# worker quand elle est autorisée. Un remplacement de worker reste refusé.
refused="$(jq -r --argjson allow "${allow_worker_removal}" '
  .resource_changes[]? | select(.type == "proxmox_virtual_environment_vm")
  | select(.change.actions | index("delete"))
  | select(($allow and (.address | contains(".worker_only[")) and .change.actions == ["delete"]) | not)
  | .address' <<<"${json}")"

if [[ -n "${refused}" ]]; then
  echo "::error::Le plan de ${cluster} supprime ou recrée des VM : ${refused//$'\n'/, }. Apply annulé — à traiter à la main."
  exit 1
fi
