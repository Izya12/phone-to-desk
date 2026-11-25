QUARANTINE — pre-rewrite (UNSAFE) test scripts, kept as evidence only
=====================================================================
These files are the versions that contained GLOBAL loop-device cleanup:

    for d in /dev/loop[0-9]*; do losetup -d "$d"; done

Inside the privileged Docker container that shares the Docker Desktop Linux
kernel with the `gm1901-rootfs-build` container, that command detaches loop
devices owned by UNRELATED containers and can corrupt an in-progress build.

They are renamed with the `.unsafe-original` suffix so that no runner, glob or
CI step can execute them. DO NOT RUN THEM and do not copy them back.

The live scripts in this directory are the rewritten, ownership-safe versions:

    lib-ownership.sh        strict ownership library (snapshots, owned-resource
                            lists, traps, foreign-resource assertions, SAFE-1)
    test-wrapper.sh         full matrix, ownership-based cleanup only
    run-harness.sh          entry point, no loop/mount operations of its own
    proof-happy-path.sh     isolated happy-path proof, ownership-based cleanup

Safety properties of the live scripts:
  * no iteration over /dev/loop*, no `losetup -D`, no `umount -a`;
  * only loop devices/mounts recorded by the run are detached/unmounted;
  * cleanup runs from EXIT/INT/TERM traps;
  * foreign loop devices and mounts are snapshotted before/after every case and
    asserted byte-identical (a change fails the case);
  * `losetup -f --show` returning a device that already existed before the run
    is treated as a race: the case aborts and the device is not touched;
  * SAFE-1 self-test proves a foreign loop device survives a full case;
  * a hard exclusivity gate (GM1901_EXCLUSIVE_OK=1) prevents running while the
    rootfs build is active.
