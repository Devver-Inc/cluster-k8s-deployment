#!/usr/bin/env bash
# Point d'entrée unique de Terraform pour un cluster, en CI comme en local.
#
# Le code est commun (terraform/stack/) ; chaque cluster n'a qu'un fichier,
# clusters/<cluster>/cluster.tfvars. Ce script ajoute ce qui est propre au
# cluster : la clé de son state, ses variables, l'identifiant <org>-<env> et
# un répertoire .terraform séparé (TF_DATA_DIR), pour enchaîner plusieurs
# clusters dans le même job sans mélanger leurs backends.
#
# Usage : cluster-tf.sh <cluster> <commande> [arguments]
#   init                        terraform init (state clusters/<cluster>/terraform.tfstate)
#   plan <fichier> [args]       plan sauvegardé dans <fichier>
#   apply <fichier> [args]      applique CE plan sauvegardé, rien d'autre
#                               (args avant le fichier, ex. -parallelism=1)
#   destroy [args]              terraform destroy
#   show-json <fichier>         plan sauvegardé au format JSON (stdout)
#   inventory <fichier>         écrit l'inventaire Ansible lu dans le state
#   output [args]               terraform output
#
# Prérequis : AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (B2) et, pour plan,
# apply et destroy, TF_VAR_vault_role_id / TF_VAR_vault_secret_id.
set -euo pipefail

cluster="${1:?Usage: cluster-tf.sh <cluster> <commande> [arguments]}"
cmd="${2:?Usage: cluster-tf.sh <cluster> <commande> [arguments]}"
shift 2

if [[ ! "${cluster}" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?-(prod|staging|dev)$ ]]; then
  echo "cluster-tf.sh: nom de cluster invalide '${cluster}' (attendu <org>-<env>, env = prod, staging ou dev)." >&2
  exit 1
fi

root="$(cd "$(dirname "$0")/.." && pwd)" # terraform/
dir="${root}/clusters/${cluster}"

# Un chemin relatif passé par l'appelant est relatif à SON répertoire, pas à
# terraform/stack/ (-chdir) : on le rend absolu.
abs() { realpath -m -- "$1"; }

tf() { terraform -chdir="${root}/stack" "$@"; }

export TF_DATA_DIR="${CLUSTER_TF_DATA_DIR:-${root}/.terraform-data}/${cluster}"

need_tfvars() {
  if [[ ! -f "${dir}/cluster.tfvars" ]]; then
    echo "cluster-tf.sh: ${dir}/cluster.tfvars introuvable." >&2
    exit 1
  fi
}

vars=(
  -var-file="${root}/network.tfvars"
  -var-file="${dir}/cluster.tfvars"
  -var="cluster_id=${cluster}"
)

case "${cmd}" in
  init)
    tf init -input=false -reconfigure \
      -backend-config="${root}/backend.hcl" \
      -backend-config="key=clusters/${cluster}/terraform.tfstate" "$@"
    ;;
  plan)
    need_tfvars
    out="$(abs "${1:?plan : fichier de plan requis}")"
    shift
    tf plan -input=false -out="${out}" "${vars[@]}" "$@"
    ;;
  apply)
    # Dernier argument = le plan sauvegardé ; on refuse un apply sans plan
    # (il recalculerait un plan différent de celui qu'on a vérifié).
    (($# >= 1)) || { echo "cluster-tf.sh: apply exige un plan sauvegardé." >&2; exit 1; }
    plan="$(abs "${!#}")"
    [[ -f "${plan}" ]] || { echo "cluster-tf.sh: plan ${plan} introuvable." >&2; exit 1; }
    tf apply -input=false "${@:1:$#-1}" "${plan}"
    ;;
  destroy)
    need_tfvars
    tf destroy -input=false "${vars[@]}" "$@"
    ;;
  show-json)
    tf show -json "$(abs "${1:?show-json : fichier de plan requis}")"
    ;;
  inventory)
    out="$(abs "${1:?inventory : fichier de sortie requis}")"
    if ! tf output -raw ansible_inventory > "${out}"; then
      rm -f "${out}"
      echo "cluster-tf.sh: pas d'inventaire dans le state de ${cluster} (cluster jamais créé ?)." >&2
      exit 1
    fi
    ;;
  output)
    tf output "$@"
    ;;
  *)
    echo "cluster-tf.sh: commande inconnue '${cmd}'." >&2
    exit 1
    ;;
esac
