cd /p; B="plat_sepolicy.cil genfs_202604.cil map_plat.cil system_ext_sepolicy.cil map_ext.cil product_sepolicy.cil plat_pub_versioned.cil vendor_sepolicy.cil"
[ "$1" = stock ] && { secilc -m -M true -G -N -c 30 -o stock.bin -f /dev/null $B 2>&1 | tail -5; for f in precompiled_sepolicy stock.bin; do echo "== $f"; seinfo $f | grep -E "Types|Allow:|Attributes|Permissive|Classes|Version"; done; }
secilc $D -m -M true -G -N -c 30 -o new.bin -f /dev/null $B dessert.cil 2>&1 | tail -8; ls -la new.bin; seinfo --permissive new.bin | tail -3
