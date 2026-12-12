# Backend S3 compatible Backblaze B2, commun à tous les clusters.
# La clé du state est propre à chaque cluster et passée par
# scripts/cluster-tf.sh : key = clusters/<cluster>/terraform.tfstate.
# Les clés d'accès B2 passent par AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY.

bucket = "devver-tfstate"
region = "eu-central-003"
endpoints = {
  s3 = "https://s3.eu-central-003.backblazeb2.com"
}

# Verrou du state (Terraform >= 1.10) : un fichier <key>.tflock posé à côté
# du state pendant un plan ou un apply. Deux runs sur le même cluster ne
# peuvent plus écrire en même temps : le second échoue avec « Error
# acquiring the state lock ».
use_lockfile = true

skip_credentials_validation = true
skip_region_validation      = true
skip_requesting_account_id  = true
skip_s3_checksum            = true
use_path_style              = true
