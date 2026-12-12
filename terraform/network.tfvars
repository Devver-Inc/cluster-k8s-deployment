# Plage réseau commune à tous les clusters RKE2, passée à chaque plan par
# scripts/cluster-tf.sh. Chaque cluster reçoit une sous-plage de subnet_size
# IP, choisie par son subnet_index (clusters/<cluster>/cluster.tfvars) :
#   IP = network_base.(network_range_start + subnet_index × subnet_size + n)
# Les 3 premières IP sont réservées aux control planes, les workers partent de
# la 4e, la dernière est l'IP MetalLB. Index pris : scripts/check-clusters.sh.
network_base        = "192.168.45"
network_range_start = 100
network_range_end   = 190
subnet_size         = 10
