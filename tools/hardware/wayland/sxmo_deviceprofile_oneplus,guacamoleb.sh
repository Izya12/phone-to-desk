#!/bin/sh
# OnePlus 7 / GM1901 (guacamoleb) device profile for Sxmo.
#
# Sxmo looks this up as sxmo_deviceprofile_<sanitized compatible>.sh through
# PATH, and ~/.config/sxmo/hooks is on that PATH, so it lives here instead of
# /usr/bin. The sanitized compatible string for this board is
# "oneplus,guacamoleb" (from /proc/device-tree/compatible).
export SXMO_MONITOR="DSI-1"
export SXMO_SWAY_SCALE="2"

# libinput/sway identifier of the Synaptics S3706B panel.
export SXMO_TOUCHSCREEN_ID="1739:0:Synaptics_S3706B"

# PMIC power key and the PMIC GPIO volume keys (gpio-keys), validated on
# hardware 2026-11-25 (KEY_VOLUMEUP 115, KEY_VOLUMEDOWN 114).
export SXMO_POWER_BUTTON="0:0:pm8941_pwrkey"
export SXMO_VOLUME_BUTTON="1:1:gpio-keys"
