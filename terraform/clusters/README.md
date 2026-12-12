# Clusters

Un cluster = **un dossier, un fichier** : `clusters/<org>-<env>/cluster.tfvars`.

Le code Terraform est commun à tous les clusters (`terraform/stack/`, qui
appelle `terraform/module/`). Le nom du dossier est l'identifiant du cluster :
`env` vaut `prod`, `staging` ou `dev`, et `org` est le reste. Cet identifiant
sert de clé du state (`clusters/<org>-<env>/terraform.tfstate`), de chemin
Vault (`devver-infra-deployment/<org>/<env>`, `kubernetes-cluster/<org>/<env>/`)
et de préfixe des VM.

Ce qui est commun et ne se touche pas pour un cluster :

| Fichier | Contenu |
|---|---|
| `terraform/stack/` | providers, Vault, DNS Cloudflare, appel du module |
| `terraform/backend.hcl` | bucket B2 des states (pas de verrou : B2 ne le permet pas) |
| `terraform/network.tfvars` | plage réseau commune, taille des sous-plages |

## Créer un cluster

1. Créer le dossier :
   ```bash
   terraform/scripts/new-cluster.sh <org>-<env>
   ```
   Il copie `_template/cluster.tfvars`, choisit le **prochain `subnet_index`
   libre** (donc les IP et les VMID) et nomme le partage NFS selon la
   convention `/volume1/NFS_K8S_<ORG>_<ENV>`.

2. Relire `cluster.tfvars` : nombre de nœuds, ressources, `proxmox_node`,
   datastores. Optionnel : `kubernetes_git_revision` (défaut `main`),
   `cluster_domain`.

3. Créer le partage NFS sur le NAS, avec un accès réservé aux IP du cluster
   (affichées par `new-cluster.sh`) : lecture/écriture, squash « Aucun
   mappage », `AUTH_SYS`. Règle de propriété du NAS : `docs/vault-nouveau-cluster.md`
   du repo kubernetes, section « Stockage NFS ».

4. PR, puis merge sur `main`. Le push crée la **structure Vault** du cluster
   (rien d'autre : jamais de VM sur un push).

5. Lancer **Actions > Provision cluster > Run workflow**, `action=create`,
   `org=<org>-<env>`. Le premier lancement prépare les secrets et s'arrête en
   listant ceux à saisir dans Vault (`vm_password`, clés SSH…). Après saisie,
   relancer la même action : VM, DNS, RKE2, Vault, ArgoCD, routes du frontal.

**Domaine** (calculé) : org `devver` → `devver.app` (prod), `staging.devver.app`,
`dev.devver.app` ; autre org → `<org>-<env>.devver.app`. Terraform crée dans
Cloudflare `<domaine>` et `*.<domaine>` en CNAME vers `dns_target`.

**Let's Encrypt** : 5 certificats par semaine pour exactement le même nom.
Pour des tests répétés, changer le nom du cluster.

## Modifier un cluster

Modifier `cluster.tfvars` puis PR et merge :

- `additional_workers_count` : ajout ou retrait de workers, appliqué par le
  push (retrait : drain et désinscription avant la destruction de la VM) ;
- CPU, RAM, disques : relancer `action=create` sur le cluster (mise à jour sur
  place, refusée si une VM devait être supprimée ou recréée).

Pour voir ce qu'un changement ferait sans rien appliquer : `action=plan`.

## Supprimer un cluster

Deux façons :

- **Lancement manuel** `action=destroy`, `org=<org>-<env>`, `confirm=<org>-<env>`.
  Puis retirer le dossier par une PR.
- **Retirer le dossier** par une PR : le push sur `main` détruit le cluster.

Dans les deux cas : VM, DNS, routes du frontal, structure et secrets Vault.
Le partage NFS du NAS reste à supprimer à la main.

## En local

Mêmes commandes que la pipeline, après export des clés B2 et AppRole :

```bash
source terraform/login.sh                                    # VAULT_ADDR + clés B2 depuis Vault
export TF_VAR_vault_role_id=… TF_VAR_vault_secret_id=…        # AppRole terraform-<org>-<env>
terraform/scripts/cluster-tf.sh <cluster> init
terraform/scripts/cluster-tf.sh <cluster> plan /tmp/<cluster>.tfplan
terraform/scripts/plan-guard.sh  <cluster> /tmp/<cluster>.tfplan
terraform/scripts/cluster-tf.sh <cluster> inventory ansible/inventory-<cluster>.ini
```

Un apply local se fait toujours sur un plan sauvegardé
(`cluster-tf.sh <cluster> apply <plan>`), et **jamais pendant un run de la
pipeline** : B2 ne permet pas de verrouiller le state.
