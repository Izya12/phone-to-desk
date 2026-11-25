---
name: oneplus7-linux-bringup
description: Investigate GM1901 guacamoleb native Linux boot, stock DTBO compatibility and external HDMI through a USB-C dock.
---

Read the project-root AGENTS.md and ONEPLUS7-LINUX-PLAN.md. Use docs/bringup-journal.md to select the earliest open gate. For boot failures compare OEM board IDs, overlay selection, paging and appended DTB offline before requesting a temporary boot. Shared userdata spans both slots. For external video trace the Type-C role and orientation through the combo PHY to MDSS DP. Record an independent physical pattern and Wi-Fi or RAM log before claiming external KMS. The GM1903 headless report and hotdog patch are comparison material.
