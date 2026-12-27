#!/bin/sh
# Kernels of ours call themselves ...-dessert-whl, some builds with a + behind it, and look for their drivers in a folder of that name.
# FAT has no links, so the folder is there under both names:   tools/module_names.sh FOLDER/modules
for _tree in "$1"/lib/modules/*-dessert-whl "$1"/lib/modules/*-dessert-whl+; do
  [ -d "$_tree" ] || continue
  case $_tree in *+) _other=${_tree%+};; *) _other=$_tree+;; esac
  [ -d "$_other" ] || cp -R "$_tree" "$_other" || exit 1
done
