# Déployer un cluster — guide de A à Z

Procédure complète pour déployer un premier cluster (`prod`) depuis un Vault
vide. Pour une org suivante, sauter aux étapes marquées **(nouvelle org)**.

Ce guide décrit la procédure **manuelle** (debug/test local). En usage normal,
une fois la pipeline CI en place (voir [section dédiée](#via-la-pipeline-ci)
en fin de fichier), tout se pilote par **push** sur `terraform/clusters/**` —
le workflow `Provision cluster` détecte automatiquement l'action à mener
selon ce qui a changé :
- **créer** un cluster : `terraform/scripts/new-cluster.sh <org>-<env>`
  (un seul fichier, `terraform/clusters/<org>-<env>/cluster.tfvars`), merger
  la PR, puis lancer `action=create` — détail dans
  [`clusters/README.md`](clusters/README.md).
- **supprimer** un cluster : supprimer le dossier soi-même (`git rm -r
  terraform/clusters/<org>/`) et merger — le destroy complet se déclenche
  automatiquement sur ce push (voir la section dédiée pour le détail).
- **ajouter/retirer un worker** : modifier `additional_workers_count` dans
  `cluster.tfvars` et merger — un retrait déclenche automatiquement un
  retrait propre du node (drain + désinscription Kubernetes) avant la
  destruction de sa VM (voir [`ansible/README.md`](../ansible/README.md#retrait-dun-worker)).

## Prérequis

```bash
export VAULT_ADDR='https://vault.devver.app'
export VAULT_TOKEN=$(cat ~/.vault-token)   # ou: vault login
vault token lookup                          # doit réussir
```

## Étape 0 — Amorçage (une seule fois, jamais répété)

Écrire les credentials B2 à la main (aucune autre source possible au tout
premier `apply` — le backend doit exister avant que Terraform sache lire Vault) :

```bash
cd terraform/vault
export AWS_ACCESS_KEY_ID='...'      # keyID Backblaze B2
export AWS_SECRET_ACCESS_KEY='...'  # applicationKey Backblaze B2

terraform init -backend-config=backend.hcl
```

Écrire dans Vault, une fois pour toutes :

```bash
vault kv put devver-infra-deployment/s3-backend \
  key_id="$AWS_ACCESS_KEY_ID" \
  application_key="$AWS_SECRET_ACCESS_KEY"

vault kv put devver-infra-deployment/vm_secret_template \
  vm_user="devver" \
  ssh_public_key="ssh-ed25519 AAAA..." \
  vm_password="CHANGE_ME" \
  ssh_private_key="CHANGE_ME"
```

## Étape 1 — Créer la structure Vault (à chaque nouvelle org)

```bash
cd terraform/vault
source ../login.sh          # relit VAULT_ADDR + AWS_* depuis Vault désormais
terraform init -backend-config=backend.hcl

# Toujours partir de l'état RÉEL de Vault (pas d'une liste tapée à la main) et
# n'y AJOUTER que la nouvelle org — jamais un remplacement complet. Une liste
# tapée en dur (ex: -var='orgs=["prod"]') RETIRE du for_each toute org absente
# de cette liste, donc la SUPPRIME au prochain apply si elle existe déjà dans
# Vault. C'est arrivé en pratique (structure de prod proposée à la destruction
# par erreur) — toujours passer par cette commande, jamais une liste en dur :
current=$(bash ../scripts/list-vault-orgs.sh)
new_orgs=$(printf '%s\n%s\n' "${current}" "test" | grep -v '^$' | sort -u | jq -R . | jq -s -c .)
terraform apply -var="orgs=${new_orgs}"
```

Crée : le mount KV `devver-infra-deployment`, la policy + role AppRole pour la
nouvelle org, et clone `vm_secret_template` → `devver-infra-deployment/<org>/<env>`
(`<org>/<env>` pour un cluster `<org>-<env>`, même découpage que
`kubernetes-cluster/<org>/<env>` ; les anciens identifiants sans env restent
à plat, ex : `devver-infra-deployment/prod`)
(une seule fois, jamais réécrit ensuite) — sans jamais toucher aux orgs déjà
existantes.

Pour un cluster nommé `<org>-<prod|staging|dev>` (format des nouveaux
clusters, voir `clusters/README.md`), le même apply crée aussi la
structure des secrets applicatifs ([`vault/k8s-secrets.tf`](vault/k8s-secrets.tf)) :
le mount KV `kubernetes-cluster` (une fois), l'auth Kubernetes
`k8s-<org>-<env>`, les policies `k8s-<org>-<env>-{platform,ghcr,tenant,backend}`,
les roles ESO et l'AppRole `devver-apps/backend-<org>-<env>`. Aucune valeur :
elles sont initialisées par `ansible/playbooks/05-vault-k8s.yml` après
l'installation de RKE2. Les anciens identifiants sans suffixe d'env sont
ignorés par cette partie.

Écrire les credentials Proxmox si pas déjà fait (secret partagé, une fois) :

```bash
vault kv put devver-infra-deployment/proxmox \
  token_id='root@pam!devver' \
  token_secret='...'
```

Récupérer le `role_id` (stable) et générer un `secret_id` (à refaire à chaque
usage si expiré, TTL 1h par défaut) :

```bash
vault read -field=role_id auth/terraform-orgs/role/terraform-prod/role-id
vault write -f auth/terraform-orgs/role/terraform-prod/secret-id
```

## Étape 2 — Compléter les secrets de l'org (action manuelle)

Remplacer les placeholders du clone (`devver-infra-deployment/prod`) par de
vraies valeurs — ne sera **plus jamais écrasé** par Terraform ensuite :

```bash
vault kv patch devver-infra-deployment/prod \
  vm_password='...' \
  ssh_private_key='...'
```

## Étape 3 — Déployer le cluster

**(nouveau cluster)** créer son dossier, un seul fichier :
```bash
terraform/scripts/new-cluster.sh <org>-<env>   # prochain subnet_index libre
```

Puis par la pipeline (`action=create`, voir [`clusters/README.md`](clusters/README.md)),
ou en local, mêmes commandes que la pipeline :

```bash
source terraform/login.sh

export TF_VAR_vault_role_id='<role_id étape 1>'
export TF_VAR_vault_secret_id='<secret_id étape 1>'

terraform/scripts/cluster-tf.sh <cluster> init
terraform/scripts/cluster-tf.sh <cluster> plan /tmp/<cluster>.tfplan   # nœuds, IP, template, tags
terraform/scripts/plan-guard.sh  <cluster> /tmp/<cluster>.tfplan
terraform/scripts/cluster-tf.sh <cluster> apply /tmp/<cluster>.tfplan
```

## Vérification

```bash
terraform/scripts/cluster-tf.sh <cluster> output metallb_ip
terraform/scripts/cluster-tf.sh <cluster> inventory /tmp/inventory.ini && cat /tmp/inventory.ini
```

## Nettoyage (si besoin)

Par la pipeline : `action=destroy` (VM, DNS, routes du frontal, Vault).

## Topologie : 1 control plane + workers

Un cluster = `node_count` control planes (etcd et API) et
`additional_workers_count` workers (les applications).

| | Défaut (template) | Pourquoi |
|---|---|---|
| Control planes | `node_count = 1`, 2 vCPU / 4 Go | Un seul hyperviseur : 3 membres etcd n'apportent aucune vraie HA et triplent les écritures etcd sur les mêmes SSD (bench du 2026-12-08, `homelab/bench-storage/RECAP.md`). `3` reste possible, `2` est refusé (quorum). |
| Workers | `additional_workers_count = 2`, 4 vCPU / 8 Go | On en ajoute quand la charge monte (push : job `add-worker`). Plus tard, déborder sur un second hôte Proxmox. |
| Applications sur le control plane | non (`control_plane_schedulable = false`) | Taint `CriticalAddonsOnly=true:NoExecute` : seuls les composants système de RKE2 y tournent, les IO des pods ne gênent plus etcd. Il faut au moins un worker. |

IP et VMID : les 3 premières IP de la sous-plage sont réservées aux control
planes (`.100` à `.102` pour l'index 0), les workers commencent à la 4e
(`.103`). Changer `node_count` ne déplace donc aucun worker. Avec
`subnet_size = 10`, il y a au plus 6 workers.

**Cluster de test perso** : dossier `<prenom>-dev`, `node_count = 1`,
`additional_workers_count = 0`, `control_plane_schedulable = true`,
`master_cpu_cores = 4`, `master_memory = 10240`. Pas de HA : un reboot coupe
tout le cluster.

Ce qui reste à faire pour chaque cluster ne change pas :
- un `subnet_index` libre, choisi par `new-cluster.sh` (la plage actuelle permet 9 clusters au total) ;
- un partage NFS dédié sur le NAS ;
- deux runs de pipeline ;
- environ 11 certificats Let's Encrypt.

## Stockage

| Disque | Datastore | Variable |
|---|---|---|
| etcd (`scsi1` du control plane, 10 Go, monté sur `/var/lib/rancher/rke2/server/db`) | `nfs-pve-prod-ssd` | `etcd_disk_size`, `etcd_disk_datastore_id` |
| Système du control plane | `nfs-pve-prod-ssd` | `master_os_datastore_id` (changer la valeur déplace le disque, sans recréer la VM) |
| Workers, cloud-init | `nfs-pve-prod-ssd` | `datastore_id` |
| Format des disques | `qcow2` (NFS) ; `raw` sur un datastore ZFS | `disk_file_format` (doit être le format réel, sinon Terraform voit un écart) |
| Volumes des applications | NAS (partage NFS du cluster) | `nfs_server`, `nfs_share` |

`nfs-pve-prod-ssd` est le RAID 1 de 2 SSD du NAS (NFSv3, lien 2,5G vers
pve-01). Depuis la migration du homelab (19-22/12/2026), toutes les VMs y sont,
devver-dev compris. Les SSD locaux ne servent plus à K8s : `SSD-PVE-DATA` est
un SSD seul (PBS), `M2-PVE-DATA` porte GNS3.

Pourquoi : etcd est très sensible à la latence de `fsync`, surtout quand un
voisin écrit beaucoup.
- Tests de charge sur sg-vr-dev (2026-11) : etcd sur le même disque que les
  pods sature et le control plane redémarre en boucle. Un disque etcd dédié a
  tenu ; il est gardé (sa propre file IO), même sur le NAS.
- Bench du 2026-12-13 (fio, test officiel etcd, critère p99 < 10 ms), au repos :
  SSD du NAS 0,34 ms, `M2-PVE-DATA` 2,9 ms, mirror local 2,1 ms. Pendant une
  grosse écriture sur le même datastore, pire attente etcd : SSD du NAS 68 ms,
  `M2-PVE-DATA` 17 s, mirror local 72 s (au-delà d'environ 1 s, etcd perd son
  leader).
- Risques acceptés : NAS éteint ou en mise à jour = VMs figées ; export NFS
  `async` sans onduleur = dernières écritures perdues en cas de coupure (etcd
  peut être corrompu : garder des snapshots etcd hors de la VM).

Le playbook `ansible/playbooks/tasks/etcd-disk.yml` formate et monte le disque
avant le démarrage de RKE2, ou y migre etcd sur un cluster en service (arrêt de
RKE2, copie, montage, redémarrage). `rke2-server` refuse de démarrer si le
disque n'est pas monté, pour ne pas repartir sur un etcd vide.

## Passer un cluster de 3 control planes à 1 + workers

Procédure suivie pour devver-dev (2026-12). Le retrait d'un control plane n'est
**jamais** fait par la pipeline (`detect-cluster-plan.sh` refuse) : étapes 3
et 4 à la main.

1. **Snapshot etcd** sur master-1 : `rke2 etcd-snapshot save --name avant-1cp`,
   copié hors du PVE.
2. **Ajouter les workers** sans toucher aux control planes :
   `node_count = 3`, `additional_workers_count = 2`, push. Job `add-worker`
   puis `configure` : les workers rejoignent le cluster, le taint est posé sur
   les 3 control planes et les applications partent sur les workers.
3. **Retirer master-3 puis master-2**, un par un :
   ```bash
   kubectl drain <nœud> --ignore-daemonsets --delete-emptydir-data
   kubectl delete node <nœud>        # RKE2 retire le membre etcd
   # sur le nœud :
   systemctl disable --now rke2-server && rke2-uninstall.sh
   ```
   Vérifier `etcdctl member list` (un membre de moins) avant le suivant.
4. **Détruire leurs VM** : `node_count = 1`, puis `terraform apply` en local
   (`-target` sur `module.cluster.proxmox_virtual_environment_vm.mixed["master-2"]`
   et `["master-3"]`), le plan ne doit montrer que ces deux suppressions.
5. **Redimensionner master-1, déplacer etcd et son disque système** : tailles et `etcd_disk_*`
   dans `cluster.tfvars`, `action=create` (mise à jour sur place, la VM
   redémarre), puis `action=configure` (`etcd-disk.yml` migre etcd). Coupure
   de l'API de quelques minutes. Le disque système se déplace avec
   `master_os_datastore_id` (`terraform apply`, à chaud, ~1,5 min pour 40 Go).

## Via la pipeline CI

Un seul workflow, [`provision-cluster.yml`](../.github/workflows/provision-cluster.yml)
(« **Provision cluster** » dans l'onglet Actions), piloté par **push** —
l'admin modifie le code (crée/supprime un dossier
`terraform/clusters/<org>/`, change `additional_workers_count`) et pousse,
le pipeline déduit l'action à mener. Déclenché automatiquement sur
`terraform/clusters/**`, `ansible/**` ou `runner-images/ansible/**`. Le job
`detect` enchaîne, pour chaque org concernée par le push :

1. **Structure Vault** — compare l'état du repo à l'état **réel** de Vault,
   et crée automatiquement la structure Vault de toute org présente dans le
   repo mais pas encore dans Vault — en **ajoutant** uniquement ces orgs à
   l'état réel de Vault, jamais en recalculant la liste complète depuis un
   scan du repo (ça a réellement failli supprimer la structure Vault de
   `prod` avec l'ancien mécanisme — éliminé structurellement ici, aucune org
   déjà connue de Vault ne peut disparaître via ce chemin). Fait **avant**
   le `terraform plan` par org ci-dessous, pour qu'une org tout juste créée
   ait déjà sa structure Vault au moment du plan (sinon le plan échouerait
   faute de credentials).
2. **Action réelle** — confirmée par un vrai `terraform plan` par org
   candidate (pas un simple diff de commits — fiable et idempotent par
   construction, voir note plus bas) : l'une de 4 actions, chacune son
   propre job : `create-cluster`, `delete-cluster`, `add-worker`,
   `remove-worker` (voir détail plus bas). Après un
   `create-cluster`/`add-worker` réussi, le job `configure` enchaîne
   **automatiquement** les playbooks Ansible — mais uniquement sur l'org
   concernée par ce push, jamais sur tous les clusters existants (voir
   [`ansible/README.md`](../ansible/README.md#pipeline-ci)).

La détection `create-cluster`/`add-worker`/`remove-worker` lit l'état **réel**
(`terraform plan`) plutôt qu'un diff entre deux commits consécutifs — même
leçon que celle déjà tirée sur l'ancien `detect-org-change.sh` : un diff à 2
commits peut rater un delta si un run échoue entre deux push, ou si
plusieurs push s'enchaînent rapidement. Une présélection légère (diff de
commit, sur quels fichiers ont changé) réduit juste le nombre d'orgs à
planifier à chaque run, sans jamais décider seule d'une action.

La structure Vault créée automatiquement contient encore les placeholders du
template (`vm_password=CHANGE_ME`, etc.) — `create-cluster` peut se
déclencher dans la foulée sur le même push dès que la structure existe, mais
échouera proprement (credentials VM invalides) tant que les vrais secrets
n'ont pas été saisis dans Vault (Étape 2 ci-dessus). Comme la saisie des
secrets se fait directement dans Vault (jamais via un commit git), aucun
push ne se reproduit automatiquement pour redéclencher `create-cluster` une
fois les secrets prêts — reprendre se fait via `workflow_dispatch` (input
`org`), seul déclenchement manuel explicite de ce workflow, utilisé
uniquement pour ce cas précis (jamais pour delete/add/remove).

### Prérequis logiciels sur le runner self-hosted

À installer une fois sur la machine qui héberge le runner (pas géré par les
workflows eux-mêmes) :
- **`terraform`** — exécute les `plan`/`apply`/`destroy`.
- **`jq`** — utilisé par `terraform/scripts/list-orgs.sh` et
  `terraform/scripts/list-vault-orgs.sh` pour parser/générer du JSON.
- **`vault`** (CLI) — utilisé par `terraform/scripts/list-vault-orgs.sh` pour
  lire l'état réel de Vault (`vault list sys/policies/acl`) et déterminer
  quelles orgs ont déjà une structure Vault. `detect-org-change.sh` compare
  cet état à celui du repo plutôt que de déduire un diff git — ce dernier
  mécanisme s'est révélé peu fiable en pratique (une création pouvait être
  "perdue" si plusieurs commits/push s'enchaînaient avant qu'un run réussisse).
  Le CLI utilise `VAULT_ADDR`/`VAULT_TOKEN` déjà exportés par
  `hashicorp/vault-action` (`exportToken: true`), pas de config supplémentaire
  à faire sur le runner au-delà de l'installation.
- **`git`** — checkout et historique (restauration du dossier d'un cluster
  supprimé). La pipeline ne committe ni ne pousse plus rien.
- **`docker`** — utilisé par les jobs `configure` et `remove-worker` de
  `Provision cluster` (voir `ansible/README.md`) pour builder/exécuter l'image
  `runner-images/ansible/Dockerfile` dans laquelle tourne tout le job (Ansible
  + `kubectl` installés uniquement dans l'image, pas sur le runner).
  L'utilisateur qui fait tourner le service `actions-runner` doit pouvoir
  lancer `docker build`/`docker run` (membre du groupe `docker`, ou
  équivalent).
- **Règle `sudo` sans mot de passe pour `chown`** — l'image Docker ci-dessus
  n'a pas de directive `USER` (tourne en root : voir `ansible/README.md#isolation`
  pour le pourquoi, après plusieurs approches avec un UID non-root
  abandonnées). Les fichiers qu'elle écrit dans le workspace partagé du
  runner (`.terraform/`, inventaire, etc.) appartiennent donc à root côté
  hôte — les jobs `remove-worker-cleanup-workspace`/`configure-cleanup-workspace`
  (voir `provision-cluster.yml`) les rendent à l'utilisateur du runner
  juste après, via `sudo chown -R`. Ajouter sur la machine runner
  (`sudo visudo`), en remplaçant `gh_runner` par l'utilisateur réel du
  service `actions-runner` et `<chemin>` par le dossier `_work` du runner :
  ```
  gh_runner ALL=(ALL) NOPASSWD: /bin/chown -R gh_runner\:gh_runner <chemin>/_work/*
  ```
  Vérifiable isolément : `sudo -n chown -R gh_runner:gh_runner
  <chemin>` doit réussir sans prompt de mot de passe.

> **Isolation** : les jobs `runs-on: self-hosted` s'exécutent **directement sur
> la machine du runner**, pas dans un conteneur éphémère — contrairement aux
> runners hébergés par GitHub. Il n'y a donc pas d'isolation filesystem/process
> stricte entre jobs ou entre runs, et pas de nettoyage garanti au-delà du
> dossier de travail du repo (les credentials injectés en variables d'env ne
> survivent pas au job qui les exporte, mais rien d'autre n'est assaini
> automatiquement). Accepté comme tel pour Terraform/Vault (repo privé, équipe
> restreinte de confiance). Les jobs `configure` et `remove-worker` de
> `Provision cluster` font exception : tout le job (y compris le login Vault)
> tourne dans le conteneur `runner-images/ansible/` (`container:` dans le
> YAML) — voir `ansible/README.md#isolation`.

### Prérequis one-shot (à faire manuellement avant le premier run)

Un AppRole `terraform-ci` dédié à la pipeline, distinct des roles
`terraform-<org>` de l'usage manuel ci-dessus — un seul role pour toutes les
orgs, car GitHub Actions ne permet pas de référencer un secret par un nom
construit dynamiquement (voir justification dans `terraform/README.md`).
Portée quasi-admin (gère `vault/` en écriture, lit toutes les orgs) : à
traiter avec la même prudence qu'un token root, protégé par le fait qu'il ne
tourne que sur le runner self-hosted et par le déclenchement manuel explicite
requis avant toute action sensible.

Sa policy et son role sont définis comme n'importe quelle autre resource de
`vault/main.tf` (`vault_policy.ci`, `vault_approle_auth_backend_role.ci`) —
`vault/` contient toute la configuration Vault du projet, `clusters/` ne fait
qu'utiliser cette configuration pour déployer. Rien à écrire à la main pour la
policy/le role eux-mêmes : ils sont créés au prochain `apply` de l'Étape 1
ci-dessus. Seuls le `role_id`/`secret_id` restent générés manuellement, comme
pour tous les autres roles (jamais dans le state) :

```bash
vault read -field=role_id auth/terraform-orgs/role/terraform-ci/role-id
vault write -f auth/terraform-orgs/role/terraform-ci/secret-id
```

> **Dette technique assumée** : ce `secret_id` n'a pas de `secret_id_ttl` (illimité
> par défaut) — il ne périme jamais et n'a donc pas besoin d'être régénéré. Bonne
> pratique standard pour une CI serait un TTL de 30-90 jours avec rotation
> périodique documentée, mais ce compromis est accepté pour l'instant (projet en
> cours de mise en place). À revisiter avant une mise en prod à plus grande échelle.

### Secrets et variables GitHub à créer (Settings du repo)

- Variable de repo (Settings > Secrets and variables > Actions > Variables) :
  `VAULT_ADDR` = `https://vault.devver.app`
- Secrets (Settings > Secrets and variables > Actions > Secrets) :
  `VAULT_CI_ROLE_ID`, `VAULT_CI_SECRET_ID` (valeurs ci-dessus) — aucun autre
  secret nécessaire, aucun secret par org.

### Ce que fait le workflow selon le cas

**Ajout d'un dossier `clusters/<org>/`** :
Le push déclenche `provision-cluster.yml` : dans le job `detect`, l'étape
Vault repère que `<org>` n'a pas encore de structure Vault et la crée
automatiquement (uniquement pour cette org, sans toucher aux autres), avant
même le `terraform plan`. `create-cluster` échoue ensuite à ce stade
(secrets encore à leurs placeholders `CHANGE_ME`).

Saisir les vrais secrets se fait **directement dans Vault** (UI ou CLI),
jamais via un commit git — aucun push ne se reproduit donc automatiquement
pour redéclencher `create-cluster` une fois les secrets prêts. Deux options
pour relancer :
- Pousser un commit (même trivial) touchant `terraform/clusters/<org>/`.
> **Création d'un cluster entièrement par la pipeline (2 lancements)** :
> 0. prérequis : le partage NFS du cluster existe sur le NAS (`nfs_share`,
>    accès réservé aux IP du cluster, squash « Aucun mappage », mêmes
>    permissions que la prod) ; les secrets communs sont saisis une
>    fois pour toutes dans `devver-infra-deployment/shared/` (`ghcr`,
>    `github`, `cloudflare`, `argocd-repos`, `traefik`) ; pour la prod (`devver.app`),
>    l'ancien enregistrement Cloudflare `devver.app` est supprimé (Terraform
>    crée `<domaine>` et `*.<domaine>` à la création du cluster) ;
>    reverse proxy frontal (routes créées par le playbook 07, voir plus bas) ;
> 1. pousser `terraform/clusters/<org>-<env>/` sur la branche, puis
>    `workflow_dispatch` (input `org=<org>-<env>`) : `detect` crée la
>    structure Vault, `prepare-secrets` initialise tous les secrets du
>    cluster (générés, copies des communs) puis **s'arrête** (warning listant
>    ce qui manque, aucune VM créée) ;
> 2. saisir `vm_password`, `ssh_public_key`, `ssh_private_key` dans
>    `devver-infra-deployment/<org>/<env>` (et tout autre secret signalé) ;
> 3. relancer le même `workflow_dispatch` : création des VMs puis `configure`.
>
> Ce garde-fou est indispensable : avec `ignore_changes` sur le compte
> cloud-init, des VMs créées sans clé SSH ne seraient plus jamais corrigées.

- Ou lancer **manuellement** `provision-cluster.yml` en `workflow_dispatch`
  (**Actions > Provision cluster > Run workflow**, input `org`, action
  `create`). Voir ci-dessous pour les autres actions.

### Relancer une action à la main

**Actions > Provision cluster > Run workflow**, choisir la branche (`main`
en usage normal, ou une branche de test), puis :

| `action` | Ce qui tourne | Quand |
|---|---|---|
| `plan` | `terraform plan` seul, résumé dans la page du run, rien n'est appliqué | Voir l'effet d'un changement (cluster.tfvars, code commun) avant de le merger ou de lancer `create` |
| `create` (défaut) | Terraform (plan, garde-fou : aucune VM supprimée ni recréée, apply), puis Ansible 01 à 07 | Création d'un cluster ; mise à jour sur place d'un cluster existant (RAM, CPU, disque etcd) ; reprise après un échec Terraform |
| `configure` | Ansible 01 à 07, sans Terraform | Échec pendant Ansible (timeout, noeud lent) ; changement dans `ansible/` à appliquer sur un cluster |
| `argocd` | `06-argocd-bootstrap` seul | Changer la révision git de l'Application racine (`kubernetes_git_revision`) ou ses paramètres ; réinstaller la racine |
| `destroy` | `terraform destroy`, routes du frontal, purge Vault | Supprimer un cluster sans passer par un push, ou un cluster créé depuis une branche |

`configure` et `argocd` relisent l'inventaire Ansible dans le state
Terraform : ils échouent clairement si le cluster n'a jamais été créé.

### Un run à la fois, sur un commit figé

- **Un seul run à la fois** (`concurrency` du workflow), push et lancements
  manuels confondus : un run lancé pendant un autre attend la fin du premier.
  GitHub ne garde qu'**un** run en attente : un troisième lancé entre-temps
  remplace le deuxième, qui est annulé (à relancer).
- **Pas de verrou du state** : B2 refuse les écritures conditionnelles dont
  `use_lockfile` a besoin (501 NotImplemented). La file d'attente du workflow
  est la seule protection : **ne jamais lancer un apply en local pendant un
  run de la pipeline**.
- **Tous les jobs travaillent sur le commit qui a déclenché le run**, jamais
  sur la tête de branche : un commit poussé pendant le run est pris par le
  run suivant, pas par celui-ci. La pipeline ne pousse plus rien elle-même
  (l'inventaire Ansible se relit depuis le state).
- **Tout apply applique un plan sauvegardé et vérifié** (`plan-guard.sh`) :
  jamais de VM supprimée ou recréée, sauf les workers retirés par
  `remove-worker`, après leur drain.
- Le **nom du run** indique l'action, le cluster et la branche (lancement
  manuel) ou le message du commit (push).

**`destroy`** : le champ `confirm` doit être exactement le nom du cluster,
et le cluster doit être connu de Vault, sinon rien n'est lancé. Si le
dossier existe sur la branche choisie, il sert tel quel ; sinon la pipeline
le restaure depuis l'historique, comme pour une suppression par push. Si le
dossier est encore sur `main` après la destruction, le retirer ensuite
: sinon le prochain push qui touche
`terraform/clusters/**` recrée sa structure Vault, avec des valeurs à
remplacer, mais sans VM.

La destruction **au push** (dossier retiré de `main`) reste en place.

**Supprimer un cluster** — supprimer `terraform/clusters/<org>-<env>/` soi-même
(`git rm -r terraform/clusters/<org>-<env>/`) et pousser sur `main` :

Le job `detect` repère la disparition du dossier (comparaison d'état Vault
vs repo, pas un diff de commit — fonctionne même si la suppression date de
plusieurs push) → job `delete-cluster` retrouve dynamiquement, via `git
log`, le dernier commit où le dossier existait encore, en restaure
seulement ce dossier (son `cluster.tfvars`, `subnet_index` compris) pour
pouvoir faire le `terraform destroy` avec le code commun courant, puis
`vault-cleanup` nettoie la structure Vault de l'org. Rien d'autre à
committer après coup — le dossier a déjà disparu dans le commit qui a
déclenché tout ça.

**Ajouter/retirer un worker** — modifier `additional_workers_count` dans
`cluster.tfvars` et pousser sur `main` :

- Valeur **augmentée** → job `add-worker` : plan sauvegardé, vérifié
  (`plan-guard.sh` : aucune VM supprimée ni recréée), puis appliqué ; il ajoute
  directement la nouvelle VM (`for_each` sur une clé `worker-N`, aucune
  autre ressource touchée), puis le job `configure` enchaîne
  **automatiquement** les playbooks Ansible sur cette org uniquement.
- Valeur **diminuée** → job `remove-worker` : voir
  [`ansible/README.md#retrait-dun-worker`](../ansible/README.md#retrait-dun-worker)
  pour la séquence complète (drain Kubernetes, désinstallation RKE2 via SSH,
  retrait du node, **puis seulement** destruction de la VM). Échoue
  explicitement sans rien détruire si le plan révèle un retrait de
  **master** (`node_count` modifié plutôt que `additional_workers_count`) —
  intervention manuelle requise dans ce cas.

**Création initiale d'un cluster** (après le premier `create-cluster` réussi,
secrets valides) : même enchaînement automatique — le job `configure`
démarre dès que `create-cluster` a réussi, applique les 3 playbooks sur
cette org uniquement.

> **Permission requise** : les commits automatiques (inventaire Ansible
> régénéré) utilisent le `GITHUB_TOKEN` par défaut du job pour pousser sur
> `main`. Vérifier que les Actions du repo ont la permission d'écriture
> (Settings > Actions > General > Workflow permissions > **Read and write
> permissions**), sinon ces steps échouent avec une erreur d'autorisation.


## Reverse proxy frontal (Traefik Manager)

À chaque création ou relance (job `configure`), le playbook
`ansible/playbooks/07-frontal-routes.yml` crée ou corrige sur le Traefik
frontal, par l'API de Traefik Manager, deux routes TCP en passthrough TLS :

| Route | Règle (SNI) | Cible | Priorité |
|---|---|---|---|
| `<cluster>-https` | `<domaine>` + `*.<domaine>` | `<IP MetalLB>:443` | 20 (10 pour un domaine racine comme `devver.app`) |
| `<cluster>-git` | `git.<domaine>` | `<IP MetalLB>:9443` | 100 |

Une route créée à la main qui vise déjà l'IP du cluster (443 ou 9443) est
remplacée. Le job `delete-cluster` supprime les deux routes au destroy (le
serversTransport `<cluster>-proxy-protocol` peut rester dans `tcp.yml`,
inutilisé et sans effet).

**IP réelle des visiteurs (PROXY protocol v2).** Les deux routes sont en
passthrough : sans rien de plus, le cluster ne voit que l'adresse du frontal.
La route `<cluster>-https` envoie donc un en-tête PROXY v2 au cluster
(serversTransport `<cluster>-proxy-protocol`, posé par le YAML brut de la route
car le formulaire de Traefik Manager ne le gère pas). Côté cluster
(playbook 03) :
- l'entrypoint `websecure` lit l'en-tête seulement depuis `frontal_source_ips`
  (`ansible/group_vars/all.yml`, `192.168.20.8/32`) ; une connexion sans
  en-tête (réseau local, accès direct à l'IP MetalLB) passe toujours ;
- le Service de Traefik est en `externalTrafficPolicy: Local` : pas de SNAT de
  kube-proxy, Traefik voit bien l'adresse du frontal ;
- le playbook 03 attend que Traefik ait redémarré avec le réglage avant que le
  07 n'active l'en-tête : dans l'autre ordre, plus aucun site HTTPS du cluster
  ne répond.

Traefik renseigne alors `X-Forwarded-For` / `X-Real-Ip` avec l'IP du visiteur
pour toutes les applications HTTP, et transmet l'en-tête PROXY aux services
TCP qui le demandent (OpenTunnel, `proxyProtocol: true`). La route
`<cluster>-git` n'envoie pas d'en-tête (l'entrypoint `gitssh` ne le lit pas).

**Prérequis, une seule fois :**
- Vault `devver-infra-deployment/shared/traefik` :

  | Clé | Contenu |
  |---|---|
  | `api_url` | `https://traefik.vops.fr/api` |
  | `api_key` | clé API de Traefik Manager (Settings → Authentication → API Key) |
  | `api_ip` | IP de Traefik Manager (`192.168.20.8`) : le nom n'existe que sur le DNS local, la pipeline l'ajoute au `/etc/hosts` du conteneur |

- Pare-feu entre réseaux :
  - runner → Traefik Manager (`192.168.20.8`), TCP 443 ;
  - Traefik frontal → plage MetalLB des clusters (`192.168.45.100-190`), TCP **443 et 9443**.
- La box ne redirige que le **443** vers le frontal : rien d'autre à ouvrir.

**API de Traefik Manager** (pour la maintenance du playbook) : en-tête
`X-Api-Key` ; les formulaires `/save` et `/delete/<nom>` répondent en JSON avec
`X-Requested-With: fetch` (sans lui, un refus n'est qu'une redirection 302) ;
champs répétés `entryPoints` / `targetIp` / `targetPort` : 2e valeur = TCP ;
`tcpRule`, `tlsPassthrough=true` et `backendsJsonTcp` (cible + priorité).
YAML brut d'une route : `GET /api/routes/<fichier>::<nom>/raw` (renvoie `raw` et
`fingerprints`), `POST` du même chemin en JSON `{content, fingerprints,
applyShared: false, applyRename: false}` ; un `/save` ultérieur conserve le
`serversTransport`.
