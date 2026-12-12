terraform {
  required_version = ">= 1.10"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.73"
    }
    # Gardé uniquement pour le bloc removed de outputs.tf (ancien
    # local_file de l'inventaire encore dans les states existants).
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}
