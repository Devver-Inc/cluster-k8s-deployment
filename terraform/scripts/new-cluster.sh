#!/usr/bin/env bash
# Crée le dossier d'un nouveau cluster : clusters/<org>-<env>/cluster.tfvars,
# copié du modèle, avec le prochain subnet_index libre et le partage NFS
# nommé selon la convention. Rien d'autre à créer ni à modifier dans le repo.
#
# Usage : new-cluster.sh <org>-<env>
# Ensuite : relire cluster.tfvars (ressources, nœud Proxmox), créer le
# partage NFS sur le NAS, ouvrir une PR. Suite dans clusters/README.md.
set -euo pipefail

cluster="${1:?Usage: new-cluster.sh <org>-<env>}"
if [[ ! "${cluster}" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?)-(prod|staging|dev)$ ]]; then
  echo "new-cluster.sh: nom invalide '${cluster}' (attendu <org>-<env>, env = prod, staging ou dev)." >&2
  exit 1
fi
org="${BASH_REMATCH[1]}"
env="${BASH_REMATCH[3]}"

root="$(cd "$(dirname "$0")/.." && pwd)" # terraform/
dir="${root}/clusters/${cluster}"
[[ ! -e "${dir}" ]] || { echo "new-cluster.sh: ${dir} existe déjà." >&2; exit 1; }

# Index déjà pris (vérifie aussi que les clusters existants sont cohérents).
taken="$(bash "${root}/scripts/check-clusters.sh" | awk '{print $2}')"
idx=0
while grep -qx "${idx}" <<<"${taken}"; do idx=$((idx + 1)); done

share="/volume1/NFS_K8S_$(tr 'a-z-' 'A-Z_' <<<"${org}")_$(tr 'a-z' 'A-Z' <<<"${env}")"

mkdir -p "${dir}"
sed -e "s/^subnet_index\([[:space:]]*\)= -1.*/subnet_index\1= ${idx}/" \
    -e "s/REPLACE_ME_ORG/${org}/g" -e "s/REPLACE_ME_ENV/${env}/g" \
    -e "s#/volume1/NFS_K8S_REPLACE_ME#${share}#" \
    "${root}/clusters/_template/cluster.tfvars" > "${dir}/cluster.tfvars"

# Vérifie le résultat (index unique, plage réseau).
bash "${root}/scripts/check-clusters.sh" >/dev/null

base="$(sed -nE 's/^network_base[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "${root}/network.tfvars")"
start="$(sed -nE 's/^network_range_start[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' "${root}/network.tfvars")"
size="$(sed -nE 's/^subnet_size[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' "${root}/network.tfvars")"
first=$((start + idx * size))

cat <<EOF
Créé : clusters/${cluster}/cluster.tfvars
  subnet_index = ${idx} → IP ${base}.${first} à ${base}.$((first + size - 1)) (MetalLB : la dernière)
  partage NFS  = ${share}

À faire :
  1. Relire clusters/${cluster}/cluster.tfvars (nœuds, ressources, proxmox_node, stockage).
  2. Créer le partage NFS ${share} sur le NAS (accès réservé aux IP ci-dessus).
  3. PR puis merge sur main : la pipeline crée la structure Vault du cluster.
  4. Lancer « Provision cluster » à la main, action=create, org=${cluster} :
     la pipeline prépare les secrets et liste ce qu'il reste à saisir dans Vault,
     puis le même lancement, refait après saisie, crée le cluster.
EOF
