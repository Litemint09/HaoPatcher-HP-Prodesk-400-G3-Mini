#!/bin/bash
# gg-setup-user.sh
# Run this on your Tahoe host with the Golden Gate SSD attached:  sudo bash gg-setup-user.sh
# It writes an admin user and skips the first-boot Setup Assistant on the SSD's Data volume.
# Optionally it enables Remote Login (SSH) and copies your Tahoe's Realtek network kext
# into the Golden Gate EFI so you can connect over the network.
# It does NOT fix the black screen: the display problem is separate.

set -u
TEST="${GG_TEST:-0}"
DATA="${DATA:-/Volumes/macOS - Data}"

if [ "$TEST" != 1 ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0"; exit 1; }
  [ -d "$DATA/private/var/db" ] || diskutil mount disk3s1 >/dev/null 2>&1
fi
[ -d "$DATA/private/var/db/dslocal/nodes/Default/users" ] || {
  echo "Cannot find the Golden Gate Data volume at: $DATA"
  echo "Attach the SSD, run 'diskutil list', and mount its 'macOS - Data' volume first."
  exit 1
}

read -r -p "New username (lowercase, no spaces): " U
read -r -p "Full name: " FN
read -r -s -p "Password: " P; echo
read -r -s -p "Password again: " P2; echo
[ "$P" = "$P2" ] || { echo "Passwords do not match."; exit 1; }
[ -n "$U" ] && [ -n "$P" ] || { echo "Username and password are required."; exit 1; }
read -r -p "Enable SSH and copy the network driver into the Golden Gate EFI? [Y/n] " NETANS
case "$NETANS" in n|N) SSH=no ;; *) SSH=yes ;; esac

GG_PW="$P" python3 - "$DATA" "$U" "$FN" "$SSH" <<'PY'
import os, sys, uuid, secrets, hashlib, plistlib

data, user, full, ssh = sys.argv[1:5]
pw = os.environ["GG_PW"]
ds = os.path.join(data, "private/var/db/dslocal/nodes/Default")

def load(p):
    with open(p, "rb") as f:
        return plistlib.load(f)

def dump(p, d, binary=True):
    with open(p, "wb") as f:
        plistlib.dump(d, f, fmt=plistlib.FMT_BINARY if binary else plistlib.FMT_XML)

def own(p, uid, gid):
    try:
        os.chown(p, uid, gid)
    except OSError:
        pass

users_dir = os.path.join(ds, "users")
taken = set()
for fn in os.listdir(users_dir):
    if not fn.endswith(".plist"):
        continue
    try:
        d = load(os.path.join(users_dir, fn))
    except Exception:
        continue
    if user in d.get("name", []):
        sys.exit("A user named '%s' already exists on this volume." % user)
    for u in d.get("uid", []):
        taken.add(str(u))
uid = 501
while str(uid) in taken:
    uid += 1

salt = secrets.token_bytes(32)
iters = 50000
entropy = hashlib.pbkdf2_hmac("sha512", pw.encode(), salt, iters, dklen=128)
shadow = plistlib.dumps(
    {"SALTED-SHA512-PBKDF2": {"entropy": entropy, "salt": salt, "iterations": iters}},
    fmt=plistlib.FMT_BINARY)

guid = str(uuid.uuid4()).upper()
rec = {
    "authentication_authority": [";ShadowHash;HASHLIST:<SALTED-SHA512-PBKDF2>"],
    "generateduid": [guid],
    "gid": ["20"],
    "home": ["/Users/" + user],
    "name": [user],
    "passwd": ["********"],
    "realname": [full or user],
    "shell": ["/bin/zsh"],
    "uid": [str(uid)],
    "ShadowHashData": [shadow],
}
upath = os.path.join(users_dir, user + ".plist")
dump(upath, rec)
os.chmod(upath, 0o600)
own(upath, 0, 0)

# make the user an administrator
gpath = os.path.join(ds, "groups", "admin.plist")
g = load(gpath)
g.setdefault("users", [])
g.setdefault("groupmembers", [])
if user not in g["users"]:
    g["users"].append(user)
if guid not in g["groupmembers"]:
    g["groupmembers"].append(guid)
dump(gpath, g)
os.chmod(gpath, 0o600)
own(gpath, 0, 0)

# home folder
home = os.path.join(data, "Users", user)
for sub in ["", "Desktop", "Documents", "Downloads", "Library", "Library/Preferences"]:
    p = os.path.join(home, sub) if sub else home
    os.makedirs(p, exist_ok=True)
    os.chmod(p, 0o755)
    own(p, uid, 20)

# skip the per-user setup panes
sa = {
    "DidSeeAccessibility": True, "DidSeeActivationLock": True, "DidSeeAppearanceSetup": True,
    "DidSeeApplePaySetup": True, "DidSeeAvatarSetup": True, "DidSeeCloudSetup": True,
    "DidSeePrivacy": True, "DidSeeScreenTime": True, "DidSeeSiriSetup": True,
    "DidSeeSyncSetup": True, "DidSeeSyncSetup2": True, "DidSeeTouchIDSetup": True,
    "DidSeeTrueTone": True, "DidSeeIntelligence": True,
    "LastSeenCloudProductVersion": "27.2.1", "LastSeenBuddyBuildVersion": "26B131",
}
sp = os.path.join(home, "Library/Preferences/com.apple.SetupAssistant.plist")
dump(sp, sa, binary=False)
os.chmod(sp, 0o600)
own(sp, uid, 20)

# mark the system setup as done
done = os.path.join(data, "private/var/db/.AppleSetupDone")
open(done, "w").close()
os.chmod(done, 0o644)
own(done, 0, 0)

# Remote Login (SSH)
if ssh == "yes":
    ld = os.path.join(data, "private/var/db/com.apple.xpc.launchd")
    os.makedirs(ld, exist_ok=True)
    dp = os.path.join(ld, "disabled.plist")
    d = load(dp) if os.path.exists(dp) else {}
    d["com.openssh.sshd"] = False
    dump(dp, d)
    own(dp, 0, 0)

print("Created user '%s' (uid %d, admin). Setup Assistant marked as done." % (user, uid))
if ssh == "yes":
    print("Remote Login (SSH) enabled for the next boot.")
PY
RC=$?
[ $RC = 0 ] || { echo "User creation failed (exit $RC). Nothing else was changed."; exit $RC; }

if [ "$SSH" = yes ] && [ "$TEST" != 1 ]; then
  echo "--- network driver ---"
  efi_of() { diskutil info "$1" | awk -F: '/APFS Physical Store/ {gsub(/ /,"",$2); print $2}' | sed 's/s[0-9]*$/s1/'; }
  GGEFI=$(efi_of disk3s1)
  TEFI=$(efi_of /)
  echo "Golden Gate EFI: ${GGEFI:-?}   Tahoe EFI: ${TEFI:-?}"
  if [ -z "$GGEFI" ] || [ -z "$TEFI" ]; then
    echo "Could not find the EFI partitions. Skipping the network driver."
  else
    mkdir -p /tmp/ggefi /tmp/tahoefi
    umount /tmp/ggefi 2>/dev/null; umount /tmp/tahoefi 2>/dev/null
    if mount -t msdos "/dev/$GGEFI" /tmp/ggefi && mount -t msdos -o rdonly "/dev/$TEFI" /tmp/tahoefi; then
      K=/tmp/tahoefi/EFI/OC/Kexts/RealtekRTL8111.kext
      if [ -d "$K" ]; then
        cp -R "$K" /tmp/ggefi/EFI/OC/Kexts/
        cp /tmp/ggefi/EFI/OC/config.plist /tmp/ggefi/EFI/OC/config.plist.bak3
        python3 - <<'PY2'
import plistlib, os
p = "/tmp/ggefi/EFI/OC/config.plist"
kd = "/tmp/ggefi/EFI/OC/Kexts/RealtekRTL8111.kext"
info = plistlib.load(open(os.path.join(kd, "Contents/Info.plist"), "rb"))
exe = info.get("CFBundleExecutable", "RealtekRTL8111")
c = plistlib.load(open(p, "rb"))
add = c["Kernel"]["Add"]
if not any(k.get("BundlePath") == "RealtekRTL8111.kext" for k in add):
    add.append({"Arch": "Any", "BundlePath": "RealtekRTL8111.kext", "Comment": "", "Enabled": True,
                "ExecutablePath": "Contents/MacOS/" + exe, "MaxKernel": "", "MinKernel": "",
                "PlistPath": "Contents/Info.plist"})
plistlib.dump(c, open(p, "wb"), sort_keys=False)
print("Network kext added to the Golden Gate EFI config (backup: config.plist.bak3).")
PY2
        plutil -lint /tmp/ggefi/EFI/OC/config.plist
      else
        echo "RealtekRTL8111.kext not found in your Tahoe EFI. Skipping the network driver."
      fi
    else
      echo "EFI mount failed. Skipping the network driver."
    fi
    sync; cd ~ || true
    umount /tmp/ggefi 2>/dev/null || diskutil unmount force /tmp/ggefi
    umount /tmp/tahoefi 2>/dev/null || diskutil unmount force /tmp/tahoefi
  fi
fi

if [ "$TEST" != 1 ]; then
  sync
  diskutil unmount "$DATA" >/dev/null 2>&1
  diskutil unmount /Volumes/macOS >/dev/null 2>&1
  echo "Done. You can now boot the Golden Gate SSD."
else
  echo "(test mode)"
fi
