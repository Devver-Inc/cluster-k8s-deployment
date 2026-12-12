# Terraform — cluster-k8s-deployment

Provisionnement de clusters RKE2 sur Proxmox, multi-organisation, avec state
sur Backblaze B2 et secrets dans HashiCorp Vault.

> Pour déployer un cluster de A à Z (commandes prêtes à copier-coller), voir
> [`DEPLOY.md`](DEPLOY.md). Ce README explique le *pourquoi* de chaque mécanisme ;
> `DEPLOY.md` est la procédure condensée.

## Structure

```
terraform/
├── backend.hcl          # backend B2 commun (bucket) ; la clé est par cluster
├── network.tfvars       # plage IP commune + taille des sous-plages
├── login.sh             # à sourcer avant un init/plan local : VAULT_ADDR + credentials B2
├── stack/               # code Terraform COMMUN d'un cluster (providers, Vault, DNS, appel du module)
├── module/              # module RKE2 (VM, allocation IP, inventaire Ansible en sortie)
├── clusters/
│   ├── README.md          # créer, modifier, supprimer un cluster
│   ├── _template/cluster.tfvars
│   └── <org>-<env>/cluster.tfvars   # SEUL fichier par cluster
├── scripts/             # cluster-tf.sh (point d'entrée), new-cluster.sh, check-clusters.sh, plan-guard.sh, detect-*
└── vault/               # config Vault (KV mount, policies, AppRole, secrets par org) en Terraform
```

Un cluster n'a qu'un fichier, `clusters/<org>-<env>/cluster.tfvars`. Le code
est commun (`stack/`) ; [`scripts/cluster-tf.sh`](scripts/cluster-tf.sh)
l'exécute pour un cluster donné : clé de state `clusters/<cluster>/terraform.tfstate`,
variables du cluster, `cluster_id` tiré du nom du dossier, répertoire
`.terraform` séparé. Pipeline et poste local utilisent les mêmes commandes.
Création, modification et suppression : [`clusters/README.md`](clusters/README.md).

## Allocation IP

La plage commune et la taille des sous-plages sont dans
[`network.tfvars`](network.tfvars). Chaque cluster choisit sa sous-plage par
`subnet_index` dans son `cluster.tfvars` :
`start = network_range_start + subnet_index × subnet_size`.

- [`scripts/new-cluster.sh`](scripts/new-cluster.sh) prend le prochain index libre.
- [`scripts/check-clusters.sh`](scripts/check-clusters.sh) refuse deux
  clusters sur le même index (job `detect` de la pipeline et CI des PR) :
  mêmes IP, mêmes VMID sinon.
- La **dernière IP de la sous-plage** est réservée à MetalLB (jamais assignée
  à un nœud), exposée en `output "metallb_ip"`.

## Convention Vault

Mount KV v2 unique : **`devver-infra-deployment`**, avec à sa racine :

- `devver-infra-deployment/proxmox` : credentials API Proxmox (`token_id`, `token_secret`), partagés entre toutes les orgs.
- `devver-infra-deployment/s3-backend` : credentials B2 (`key_id`, `application_key`) pour le backend S3, partagés entre toutes les orgs.
- `devver-infra-deployment/ansible` : réservé pour un usage futur, pas encore géré par ce Terraform (pas de policy dessus pour l'instant).
- `devver-infra-deployment/vm_secret_template` : secret "template" (`vm_user`, `ssh_public_key`, `vm_password`/`ssh_private_key` en placeholders) saisi manuellement une fois, cloné vers chaque nouvelle org.
- `devver-infra-deployment/shared/<nom>` : secrets communs à tous les clusters (`ghcr`, `github`, `cloudflare`, `argocd-repos`, `traefik`), saisis une fois, recopiés dans chaque cluster par `05-vault-seed.yml`.
- `devver-infra-deployment/<org>/<env>` : secrets VM du cluster `<org>-<env>`, copie du template créée automatiquement par `vault/` (voir plus bas). `vm_password`/`ssh_private_key` y restent les placeholders du template tant que tu ne les as pas remplacés à la main ; une fois remplacés, plus jamais écrasés par un futur apply. Le playbook 03 y ajoute `kubeconfig` et `rke2_token`.
- `devver-infra-deployment/clusters/<org>-<env>` : fiche du cluster (domaine, préfixe Vault, storage class…), écrite par `06-argocd-bootstrap.yml`.

Les secrets applicatifs du cluster sont dans un autre mount, `kubernetes-cluster/<org>/<env>/`, créé par [`vault/k8s-secrets.tf`](vault/k8s-secrets.tf) et lu dans le cluster par External Secrets.

Une policy read-only + un role AppRole dédiés existent par cluster (`terraform-<org>-<env>` : accès à `proxmox` + `<org>/<env>`), créés par `vault/`, pour l'usage local. La pipeline utilise un seul role, `terraform-ci`. Un role à part (`terraform-backblaze`, TTL court) ne donne accès qu'à `devver-infra-deployment/s3-backend`.

### Comment `devver-infra-deployment/<org>/<env>` est créé, sans jamais être réécrit

`vault/main.tf` contient une resource `vault_kv_secret_v2.org_secret` (`for_each` sur
la liste des orgs) qui clone `vm_secret_template` vers `<org>` — **mais seulement à la
création**. Elle porte `lifecycle { ignore_changes = [data_json] }` : dès que le secret
existe, Terraform ignore toute différence entre le contenu réel dans Vault et ce que le
`.tf` décrirait, même en relançant `apply` pour d'autres orgs. Concrètement :

- 1er `apply` pour une nouvelle org → le secret `<org>` est créé avec `vm_user`/`ssh_public_key`/`vm_password`/`ssh_private_key` copiés du template (les placeholders de `vm_password`/`ssh_private_key` atterrissent donc dans le state de `vault/` à ce moment précis).
- Toute modification manuelle ensuite dans l'UI Vault (remplacer les placeholders `vm_password`/`ssh_private_key` par de vraies valeurs, changer la clé SSH publique...) est **définitivement préservée** et ne remonte plus jamais dans le state — Terraform ignore ce secret après sa création.

Cette resource vit uniquement dans `vault/` (Terraform admin) — les `clusters/<org>/`
ne font que **lire** `<org>` (`data source`), jamais écrire, donc aucun de ces secrets
n'atterrit dans leur state à eux. Seul le state de `vault/` contient une trace de ces
champs, et uniquement les placeholders initiaux pour `vm_password`/`ssh_private_key` —
jamais les vraies valeurs.

### Pourquoi les credentials B2 ne sont pas lues via une data source Terraform

Le backend S3 (`terraform { backend "s3" {} }`) doit être résolu **avant**
que Terraform puisse évaluer quoi que ce soit d'autre, y compris une
`data "vault_kv_secret_v2"` — impossible donc de lire les credentials B2
depuis Vault *via le module lui-même* sans se retrouver dans une dépendance
circulaire (il faudrait le backend pour interroger Vault, et Vault pour
configurer le backend). Vault reste malgré tout la source de vérité : les
credentials B2 sont récupérées à part, juste avant chaque `init`, via
[`login.sh`](login.sh) — jamais commitées ni codées en dur. Ce même script
force aussi `VAULT_ADDR` (évite le fallback silencieux vers `127.0.0.1:8200`
si la variable n'est pas déjà exportée dans le shell).

## Mise en place

Trois grandes étapes, qui correspondent aux jobs de la pipeline CI
(voir [`DEPLOY.md`](DEPLOY.md#via-la-pipeline-ci)) :
**0-1. créer la structure Vault** → **2. action manuelle (compléter les secrets)** → **3. déployer l'infra**.

### 0. Amorçage — le seul point où Vault n'est pas encore la source

Le tout premier `apply` de `vault/` est l'exception inévitable : Vault n'a pas encore
de secret `devver-infra-deployment/s3-backend` à ce stade (c'est cet apply qui crée le
mount KV où on l'écrira), donc les credentials B2 doivent être saisies manuellement une
seule fois, ici seulement :

```bash
cd vault
export VAULT_TOKEN=...          # token admin/root
export AWS_ACCESS_KEY_ID=...    # clés B2 (saisies à la main, uniquement ici)
export AWS_SECRET_ACCESS_KEY=...

terraform init -backend-config=backend.hcl
```

Écrire ensuite les credentials B2 dans Vault, une fois pour toutes, pour que tous les
runs suivants (y compris les prochains `apply` de ce même dossier) les récupèrent
depuis Vault plutôt qu'à la main :

```bash
vault kv put devver-infra-deployment/s3-backend key_id=... application_key=...
```

Écrire aussi le template, avant le premier `apply` (il est lu par la resource qui clone
vers chaque org) — `vm_password`/`ssh_private_key` y sont de simples placeholders, à
remplacer ensuite dans chaque `<org>` individuellement, jamais utilisés tels quels :

```bash
vault kv put devver-infra-deployment/vm_secret_template \
  vm_user=devver \
  ssh_public_key="ssh-ed25519 ..." \
  vm_password="CHANGE_ME" \
  ssh_private_key="CHANGE_ME"
```

### 1. Créer/mettre à jour la structure Vault (à chaque ajout d'org)

En temps normal, c'est le push du dossier du cluster sur `main` qui le fait.
À la main, **toujours partir de la liste réelle de Vault** : une liste tapée
en dur retire, donc supprime, toute org qui n'y figure pas.

```bash
cd vault
source ../login.sh   # VAULT_ADDR + AWS_ACCESS_KEY_ID/SECRET depuis Vault désormais

terraform init -backend-config=backend.hcl
current=$(bash ../scripts/list-vault-orgs.sh)
orgs=$(printf '%s\n%s\n' "${current}" "<org>-<env>" | grep -v '^$' | sort -u | jq -R . | jq -s -c .)
terraform plan -var="orgs=${orgs}" -out=/tmp/vault.tfplan   # rien ne doit être détruit
terraform apply /tmp/vault.tfplan
```

Ça crée (ou laisse intact si déjà existant) : le mount KV, la policy + role AppRole de
chaque org, et le secret `devver-infra-deployment/<org>/<env>` cloné depuis le template.

Écrire les credentials Proxmox si pas déjà fait :
```bash
vault kv put devver-infra-deployment/proxmox token_id=... token_secret=...
```

Récupérer le `role_id` (stable, pas besoin de le régénérer) et générer un `secret_id`
pour l'org (jamais stocké dans le state) :
```bash
vault read -field=role_id auth/terraform-orgs/role/terraform-<org>-<env>/role-id
vault write -f auth/terraform-orgs/role/terraform-<org>-<env>/secret-id
```

### 2. Action manuelle — compléter les secrets de l'org

Dans l'UI Vault (ou CLI), sur `devver-infra-deployment/<org>/<env>` fraîchement créé (le premier `action=create` liste ce qui manque) :
remplacer les placeholders `vm_password`/`ssh_private_key` par de vraies valeurs, ou
ajuster `vm_user`/`ssh_public_key` si cette org a besoin de credentials différents du
template. Ces valeurs ne seront plus jamais écrasées par Terraform.

```bash
vault kv patch devver-infra-deployment/<org>/<env> vm_password='...' ssh_private_key='...'
```

### 3. Déployer un cluster

En temps normal par la pipeline (voir [`clusters/README.md`](clusters/README.md)).
En local, mêmes commandes :

```bash
source terraform/login.sh   # VAULT_ADDR + AWS_ACCESS_KEY_ID/SECRET depuis Vault

export TF_VAR_vault_role_id=...
export TF_VAR_vault_secret_id=...

terraform/scripts/cluster-tf.sh <cluster> init
terraform/scripts/cluster-tf.sh <cluster> plan /tmp/<cluster>.tfplan
terraform/scripts/plan-guard.sh  <cluster> /tmp/<cluster>.tfplan
terraform/scripts/cluster-tf.sh <cluster> apply /tmp/<cluster>.tfplan
```

L'inventaire Ansible est une **sortie Terraform** (`ansible_inventory`),
relue depuis le state quand il en faut un (groupes `[server]` pour les
control planes, `[agent]` pour les workers) :
`terraform/scripts/cluster-tf.sh <cluster> inventory ansible/inventory-<cluster>.ini`.
Il n'est plus committé : la pipeline ne pousse rien sur le repo.

## Pipeline CI

Les étapes ci-dessus sont automatisées par
[`provision-cluster.yml`](../.github/workflows/provision-cluster.yml) : le
push du dossier sur `main` crée la structure Vault (étape 1), la saisie des
secrets reste manuelle (étape 2), puis `action=create` en lancement manuel
déploie le cluster (étape 3). Les contrôles des PR sont dans
[`ci.yml`](../.github/workflows/ci.yml). Détail, setup initial (AppRole
`terraform-ci`, secrets GitHub) et prérequis du runner :
[`DEPLOY.md`](DEPLOY.md#via-la-pipeline-ci).
