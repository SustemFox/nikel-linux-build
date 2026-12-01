#!/bin/sh
# The SHIFT6m camera HAL (libcameracustom, CamCal ver1210) opens the
# literal path "/dev/CAM_CAL_DRVCAM_CAL_DRV" - its name is glued twice.
# The kernel node is /dev/CAM_CAL_DRV, so give the HAL the name it wants.
# Container /dev is tmpfs, so this has to run on every boot. See issue #2.
A="lxc-attach -n android --"
i=0
while [ $i -lt 60 ]; do
    if $A /system/bin/ls /dev/CAM_CAL_DRV >/dev/null 2>&1; then
        $A /system/bin/ln -sf /dev/CAM_CAL_DRV /dev/CAM_CAL_DRVCAM_CAL_DRV
        # restart the HAL so it reads the EEPROM on its first open
        $A /system/bin/setprop ctl.restart camerahalserver
        exit 0
    fi
    i=$((i + 1))
    sleep 2
done
echo "camcal-link: /dev/CAM_CAL_DRV did not appear" >&2
exit 1
