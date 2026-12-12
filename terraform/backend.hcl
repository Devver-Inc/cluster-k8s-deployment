# Backend S3 compatible Backblaze B2, commun à tous les clusters.
# La clé du state est propre à chaque cluster et passée par
# scripts/cluster-tf.sh : key = clusters/<cluster>/terraform.tfstate.
# Les clés d'accès B2 passent par AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY.

bucket = "devver-tfstate"
region = "eu-central-003"
endpoints = {
  s3 = "https://s3.eu-central-003.backblazeb2.com"
}

# PAS de verrou du state : B2 refuse les écritures conditionnelles dont
# use_lockfile a besoin (testé le 2026-12-12 : PutObject If-None-Match →
# 501 NotImplemented, donc TOUS les plans échoueraient). Les runs de la
# pipeline sont mis en série par la concurrency du workflow ; ne jamais
# lancer un apply en local pendant un run.

skip_credentials_validation = true
skip_region_validation      = true
skip_requesting_account_id  = true
skip_s3_checksum            = true
use_path_style              = true
