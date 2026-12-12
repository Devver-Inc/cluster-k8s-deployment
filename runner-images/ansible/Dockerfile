# Image des jobs "configure" et "remove-worker" de provision-cluster.yml —
# construite et poussée sur GHCR par .github/workflows/build-ansible-image.yml.
#
# Tag = empreinte du contenu (hashFiles de ce Dockerfile + ansible/requirements.yml),
# calculée à l'identique par les deux workflows : toute modification de l'un
# de ces fichiers produit une nouvelle image, sans version à incrémenter.
# Le push qui modifie ces fichiers déclenche le build ; provision-cluster.yml
# (job detect) refuse de démarrer si l'image correspondante n'existe pas.
#
# Contient tout ce dont le job a besoin, y compris le login Vault
# (hashicorp/vault-action tourne dans ce même conteneur) : Ansible + la
# collection community.hashi_vault, le CLI vault (pour fetch-ssh-key.sh), git
# (actions/checkout), un client SSH (connexion aux VMs cibles), jq (utilisé
# par terraform/scripts/list-orgs.sh dans le job list-clusters), kubectl
# (utilisé par le job remove-worker pour drainer/désinscrire un node avant
# que Terraform ne détruise sa VM — voir fetch-kubeconfig.sh et
# playbooks/04-remove-node.yml) et terraform (le job remove-worker fait tout
# son init/plan/apply dans ce même conteneur, entre le drain Kubernetes et le
# playbook SSH — découvert en CI : "terraform: not found" sans ce binaire).
#
# Aucune directive USER : le conteneur tourne en root (comportement Docker
# standard). Volontaire — voir .github/workflows/proxmox-deploy-cluster.yml
# (jobs configure/remove-worker) pour le pourquoi : faire tourner ce
# conteneur avec un UID non-root injecté depuis l'extérieur (container:
# options: --user) a été tenté puis abandonné, après une cascade de bugs
# NSS/$HOME (ssh-keygen, tmp local Ansible, son ControlPath SSH...) propres
# à un UID sans entrée /etc/passwd/home dir réel. Les fichiers que ce
# conteneur écrit dans le workspace partagé du runner self-hosted
# appartiennent donc à root côté hôte — remis à l'UID du runner juste après
# par un job à plat dédié (voir remove-worker-fix-ownership/
# configure-fix-ownership dans le workflow), pas en modifiant ce conteneur.
FROM python:3.12-slim

ARG VAULT_VERSION=1.17.6
# Alignée sur rke2_version dans ansible/group_vars/all.yml (v1.36.5+rke2r1) —
# kubectl reste compatible +/- 1 version mineure avec le serveur, mais autant
# matcher précisément.
ARG KUBECTL_VERSION=v1.36.5
# Bootstrap d'ArgoCD (playbooks/06-argocd-bootstrap.yml : helm upgrade --install).
ARG HELM_VERSION=v3.22.0
# DOIT être égale à TF_VERSION de .github/workflows/provision-cluster.yml
# (jobs Terraform à plat) : un state écrit par une version plus récente n'est
# plus lisible par une plus ancienne. >= 1.10 pour le verrou use_lockfile.
ARG TERRAFORM_VERSION=1.15.9

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        git \
        openssh-client \
        curl \
        unzip \
        ca-certificates \
        jq \
    && curl -fsSL -o /tmp/vault.zip \
        "https://releases.hashicorp.com/vault/${VAULT_VERSION}/vault_${VAULT_VERSION}_linux_amd64.zip" \
    && unzip -o /tmp/vault.zip -d /usr/local/bin \
    && rm /tmp/vault.zip \
    && curl -fsSL -o /tmp/terraform.zip \
        "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_amd64.zip" \
    && unzip -o /tmp/terraform.zip -d /usr/local/bin \
    && rm /tmp/terraform.zip \
    && curl -fsSL -o /usr/local/bin/kubectl \
        "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" \
    && chmod +x /usr/local/bin/kubectl \
    && curl -fsSL -o /tmp/helm.tgz \
        "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" \
    && tar -xzf /tmp/helm.tgz -C /tmp linux-amd64/helm \
    && mv /tmp/linux-amd64/helm /usr/local/bin/helm \
    && rm -rf /tmp/helm.tgz /tmp/linux-amd64 \
    && rm -rf /var/lib/apt/lists/*

# Version épinglée strictement : ~=2.17 résolvait vers 2.21.4 (probablement
# une pré-release/version très récente publiée sous ce schéma), qui a un bug
# de découverte des group_vars/<nom-groupe>.yml — group_vars/all.yml se
# chargeait mais pas group_vars/server.yml ni agent.yml malgré une
# appartenance de groupe correcte (group_names confirmé correct). 2.17.6 est
# une version stable connue sans ce problème.
# hvac pinné aussi : non pinné auparavant, installait la dernière version
# disponible au build — même risque que ansible-core~=2.17 (résolution vers
# une version imprévue). 2.3.0 est une version stable largement utilisée.
RUN pip install --no-cache-dir \
        ansible-core==2.17.6 \
        hvac==2.3.0

# Chemin explicite et fixe (indépendant de $HOME, qui peut différer entre le
# build de l'image et le runtime du job GitHub Actions container: — le
# comportement par défaut d'ansible-galaxy, ~/.ansible/collections, s'est
# révélé invisible à ansible-playbook au runtime malgré une installation
# réussie au build). ANSIBLE_COLLECTIONS_PATH ci-dessous force les deux à
# chercher/écrire au même endroit.
ENV ANSIBLE_COLLECTIONS_PATH=/usr/share/ansible/collections
COPY ansible/requirements.yml /tmp/requirements.yml
RUN mkdir -p /usr/share/ansible/collections \
    && ansible-galaxy collection install -r /tmp/requirements.yml -p /usr/share/ansible/collections \
    && rm /tmp/requirements.yml
