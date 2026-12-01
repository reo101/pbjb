#!/bin/sh
##SSH server
[ -f /mnt/secure/etc/dropbear_ed25519_host_key ] || /mnt/secure/bin/dropbearkey -t ed25519 -f /mnt/secure/etc/dropbear_ed25519_host_key
exec /mnt/secure/bin/dropbear -m -b /mnt/secure/etc/motd -B -Y "$(cat /mnt/secure/etc/passwd)" -H /mnt/secure -r /mnt/secure/etc/dropbear_ed25519_host_key -r /etc/dropbear/dropbear_rsa_host_key
