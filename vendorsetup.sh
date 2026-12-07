# Compat
cd hardware/lineage/compat
git fetch https://zenin.crwnd.dev/xiaomi-sm8735-dev/hardware_lineage_compat seventeen
git cherry-pick f770e5dff34084356d90a967b17d51a87e55fa0a
croot

# Fw/AV
cd frameworks/av
git fetch https://github.com/sm8735-dev/frameworks_av sixteen
git cherry-pick 56010073ba52d4b55683da314a3750c8e2e029fd
croot

# Signing keys
rm -rf vendor/yaap/signing/keys
git clone https://zenin.crwnd.dev/xiaomi-sm8735-dev/keys -b master vendor/yaap/signing/keys

# YAAP vendor
cd vendor/yaap
git fetch https://github.com/sm8735-dev/vendor_yaap sixteen
git cherry-pick 2a41fb363dc64d419875a3757b59b8b68d776128 9e5789cbad572f72d2cc7db079dd785aaf2fbad9
croot
