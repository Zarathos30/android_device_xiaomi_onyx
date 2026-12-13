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

# Voltage
cd vendor/voltage
git fetch https://github.com/sm8735-dev/vendor_voltage 17
git cherry-pick 67ac8f99f0690c96d8295813feeb97c30072adad
croot
