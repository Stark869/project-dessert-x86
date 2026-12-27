Secure Boot chain for Project Dessert x86 (docs/secure-boot.md)

shimx64.efi  shim 16.1 (Fedora shim-x64-16.1-7, Fedora 45), signed by "Microsoft Corporation UEFI CA 2011".
             sha256 351e131d3c4a636704e9cae7d1296baf8a05beca9922cfebbfa48933c9bf1ad3
mmx64.efi    MokManager from the same package (signed by Fedora's key, which shim trusts).
             sha256 ed4442fa88cccba3a9e6a32d21a8f4c56bf5aab184f1fb9aadde8d3a9d04dc27
             Source: https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Everything/x86_64/os/Packages/s/shim-x64-16.1-7.x86_64.rpm
             (rpm sha256 04b7132d6316bff71427120b6aba85eb4490b2621ccb2f2559bd321ccb25f028), unpacked by tools/secureboot/fetch_shim.sh.
             shim is BSD-2-Clause licensed: https://github.com/rhboot/shim/blob/main/COPYRIGHT
             Source of this build: https://src.fedoraproject.org/rpms/shim-unsigned-x64
DESSERT_MOK.cer
             Project Dessert x86's Machine Owner Key certificate (DER, "Project Dessert x86 Secure Boot (MOK)",
             sha256 fingerprint 3B:44:EC:A5:01:83:3A:EF:DE:22:05:72:29:74:A1:E4:65:5A:1A:B5:70:85:F3:FC:77:C8:53:9A:30:2C:92:7E).
             Enrol it once in MokManager; every published kernel is signed with its private key (kept by the maintainer).
