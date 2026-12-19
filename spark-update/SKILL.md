---
name: spark-update
description: Update two DGX Sparks carefully and repeatably. Takes one word - preflight, lane1, lane2 or lane3. preflight only reads; a lane runs only with the owner's "go" line. lane2 (kernel, driver, Tailscale, network manager, netplan) is the staged method that updated two Sparks on 2026-12-18. Use when the owner asks to update, patch or upgrade the Sparks, or types /spark-update.
argument-hint: preflight | lane1 | lane2 | lane3
---

# spark-update

The only way the Sparks get `apt upgrade` or firmware. Source: this folder
(`<skill>` below). Run its scripts from here. Records go to `update-records/`
in this folder, or to `RECORDS_DIR` if `site.env` sets it.
`groups.sh` is the one list that sorts packages into groups; change it there only.

Read `site.env` first. It names the two Sparks and the login. Below, **A** is
`SPARK_A` (updated first), **B** is `SPARK_B` (the one the operator machine
reaches by name), `<user>` is `SPARK_USER`, and `<A_FROM_B>` is the address B
reaches A on, over the cable between them. If `site.env` is missing, stop and
ask the owner to fill it in from `site.env.example`.

What has run for real: lane2, once, on two Sparks, on 2026-12-18. lane1 has
only been rehearsed and lane3 has never run. Say so in any report that leans
on them.

## The word

- `preflight`: step 1 only, then stop.
- `lane1`: ordinary packages that cannot cut a Spark off the network or
  change how it boots, plus openssh (it faces the network and its security
  fixes go in here). Kept out: kernel, GPU driver, firmware, firmware
  updaters, the ConnectX updater, Docker, the NVIDIA container toolkit, and
  the network-and-boot group: NetworkManager, netplan, cloud-init and
  NVIDIA's cloud-init add-on, systemd, tailscale, NCCL, the DGX OS release
  package and the DGX OTA meta package.
- `lane2`: the kernel and its matching 580 driver, then Tailscale, then the
  network manager, then netplan. One step at a time, each with its own way
  back and its own check; the next step runs only if the one before passed.
  It runs from `staged/` (step 4b). It does NOT carry lane1's ordinary
  packages: run lane1 for those.
- `lane3`: firmware through `fwupdmgr` only, matched by Device ID. There is
  no way back from firmware.

No lane moves these; each needs the owner's yes by name, and then goes in as
one more step in `segD.sh`'s shape (copies saved, plan checked, installed,
checked): systemd, cloud-init and NVIDIA's add-on, NCCL, the DGX OS release
package, the DGX OTA meta package, and every package that changes how a
Spark starts (`nvidia-spark-grub-*`, `nvidia-spark-initcall-*`).

Fixed rules:
- The GPU driver stays 580.x. Any 590.x or newer on offer is a hard stop.
  So is an NVIDIA module built by DKMS.
- sudo is the owner's. Claude uses sudo only inside a lane2 run, only while
  the temporary rule the owner installed with their own password is in place
  (`staged/sudo-rule.sh`, step 4b), and only for the staged scripts and the
  checks step 4b names. Everywhere else: no sudo from Claude, not even
  `sudo -n true`.
- One Spark at a time, A first. B is touched only when A has passed every
  step and its watch. If A fails a check, B is left alone. The Spark that is
  not being updated, and the cable between the two, are the back door to the
  one that is.
- Read the box, assume nothing: what runs on which Spark is read from
  `docker ps` and the owner's `workloads.md` on the day. No model name is a
  rule in this skill.
- A healthy system comes first. A model that does not come back after an
  update is reported with its log; it is never a reason to undo the update.
- Reaching them: B by name from the operator machine,
  `ssh <user>@<B>`. A through B over the cable, `ssh <user>@<A_FROM_B>` run
  on B.

lane2's conditions (learnt 2026-11-20 and 2026-12-18):
- A new driver removes the older kernels' 580 modules, and Ubuntu's archive
  keeps only its newest 580 build. So after step 1 the old kernel still
  starts, but without the GPU.
- The way back is saved first: `lib.sh`'s `repack` rebuilds every package
  the step replaces from its installed files and checks it path by path and
  against the package's own md5sums. `undo1.sh` puts them back. On
  2026-12-18 apt planned that way back cleanly on both Sparks (simulated);
  it has never been run for real. Say so in the report.
- The new kernel's first start is a one-time trial: the old kernel stays the
  standing choice (`GRUB_DEFAULT=saved`), `grub-reboot` picks the new one
  once. A failed start, a boot loop or a power cut lands back on the old
  kernel. The script never restarts a Spark into a new kernel as its default.
- The start-up menu does not need to be visible for this (`menu-visible.sh`
  is not a lane2 step; it stays for the day someone must pick a kernel by
  hand at the box).

## 1. Preflight (read-only, everything stays up)

On the operator machine: `bash <skill>/run-preflight.sh <lane> both`. It sends
`groups.sh` and `preflight.sh` to each Spark and saves
`update-records/<date>-<spark>-preflight.md`: kernel, driver, DGX OS, every
firmware fwupdmgr shows (with Device IDs), ConnectX-7 firmware, boot memory,
cable link, free disk, holds, package-list age, installed kernels (and which
have 580 modules), the GRUB menu, and a simulated upgrade in five groups:
kernel and driver; firmware and updaters; Docker and toolkit; network, logins,
boot and NCCL; everything else.
For lane1 or lane2, also rehearse: `bash <skill>/run-preflight.sh <lane> both rehearsal`
saves `<date>-<spark>-<lane>-rehearsal.md`, the lane played with its holds
on a private copy of dpkg's status (no sudo, no real hold). For lane2 the
rehearsal still plays the whole network-and-boot group at once: read it as
the list of what is on offer, not as what lane2 will install. lane2 installs
only what the go line names.
If the package lists are stale, refreshing them needs sudo: say so under
"Needs your hand" and use what is there. If the word was `preflight`, report
and stop.

## 2. Go check

A lane runs only if the owner's message has a go line, for example:
- `go lane1 <A> <B>`
- `go lane2 <A> <B> kernel 7.0.0-1027-nvidia=7.0.0-1027.28~24.04.1 driver 580.196.07-0ubuntu0.24.04.1 tailscale 1.106.6 network-manager 1.46.0-1ubuntu2.9 netplan 1.1.2-8ubuntu1~24.04.3`
  (kernel and driver always; tailscale, network-manager and netplan each
  only if the owner wants that step: a step with no version is skipped)
- `go lane3 <A> <B> <Device ID>=<new version>; <Device ID>=<new version>`
  (one pair per device, exactly as the preflight lists them; two devices on
  a Spark can both be called "UEFI Device Firmware", so the ID decides)

The versions must be the exact ones from a preflight. No go line: run the
preflight and stop. A brief from the owner that names the same versions in
plain words counts as the go line; write it down in the record in this form.

## 3. Workloads down, on the Spark about to be updated

`workloads.md` beside this file is the owner's list of what runs on each
Spark and how each thing is stopped, started and checked
(`workloads.example.md` shows the shape). If it is missing, list `docker ps`
on that Spark and ask the owner how each thing is stopped and started. Do
not guess a stop command.

1. Wait until nothing is in flight on what you are about to stop: the
   scheduled jobs `workloads.md` names are idle, and the serving endpoint
   shows no live request twice, two minutes apart.
2. Take the readings `workloads.md` names and save them for step 5. On
   2026-12-18 these were vLLM's "GPU KV cache size" log line and one timed
   reply to a fixed prompt.
3. Say what would stop, then stop it, with the owner's own stop commands.
   Stop only what runs on that Spark. A workload that spans both Sparks
   cannot be stopped on one: stop it on both before A, and bring it back
   only after B.
4. Confirm it is down the way `workloads.md` says (a health address that
   now refuses, a container that is gone).

## 4a. lane1 and lane3: one script per Spark, the owner runs it

How the update script behaves (lane1): sudo asks for the password once; the
script then runs as a systemd job of its own, so it carries on if the window
or the Wi-Fi drops; everything goes to `/var/log/spark-update-*.log` on the
Spark (readable without sudo), whose last line is DONE or FAILED; it never
asks a question (a changed settings file is kept as it is); it restarts no
services during the run and restarts the Spark once at the end; it leaves
real holds on everything outside "everything else"; and it masks NVIDIA's
`nvidia-spark-run-apt-upgrade-once` service so it can never run a full
upgrade by itself. `update-template.sh` refuses lane2.

1. Copy `update-template.sh` (lane1) or `firmware-template.sh` (lane3) to
   `update-records/<date>-<spark>-<lane>.sh`. Fill the `@...@` lines from
   the go line, and for lane1 replace the `# @GROUPS@` line with the whole
   of `groups.sh`. Also write `<date>-<spark>-<lane>-allowed.txt`, the
   package names the rehearsal listed under "What would install or upgrade";
   `@ALLOWED@` is its full path on the Spark.
2. Copy the files to `~/spark-update/` on that Spark (plain copy, no sudo).
   Before the line goes out, write down that the Spark's Wi-Fi connection
   is set to join by itself
   (`nmcli -f connection.autoconnect connection show <WIFI_NAME>`).
3. Give the owner one line, and name the window it goes in:
   - B: `ssh -t <user>@<B> 'sudo bash ~/spark-update/<file>.sh'`
   - A: `ssh -t <user>@<B> "ssh -t <user>@<A_FROM_B> 'sudo bash ~/spark-update/<file>.sh'"`
4. The script refuses and changes nothing if apt or fwupdmgr offers anything
   other than the go line, anything 590, anything kept out (a new package
   cannot be held, so it checks those too), or a removal the go line did not
   name. It never autoremoves.
5. lane3: never cut power; a blank screen through several resets is normal.
   Wait 30 minutes before calling it stuck. Say this to the owner with the line.
6. Wait for the owner's "done". If the window dropped, read the log on the Spark.
   If the Spark has not answered on the network ten minutes after its restart,
   tell the owner in one plain step what to look at on the box. Then check that Spark:
   `bash <skill>/run-preflight.sh <lane> <spark> after`, and compare with the
   preflight: it answers; kernel and driver unchanged; boot memory the same;
   cable link up; nvidia-smi sees the GPU; Docker up; ConnectX-7 firmware
   unchanged unless lane3; the holds in place; the upgrade-once service masked.
7. A passed: do B the same way, now. A failed: stop, leave B alone, report.

## 4b. lane2: the staged run, one Spark at a time

`staged/` holds the scripts that updated two Sparks on 2026-12-18, with
that day's versions, the login and the Wi-Fi interface moved out into
`run.env`. Do not rewrite them for a run; fill in `run.env`. Each `seg*.sh`
starts itself as a systemd job, logs to `/var/log/spark-run-<segment>-*.log`
(last line DONE or FAILED), and refuses on the wrong Spark or when the
kernel running is not the one it expects.

Prepare, per Spark (no sudo):
1. Copy `staged/run.env.example` to `update-records/<date>-<spark>-run.env`
   and fill it from `site.env`, the go line and the preflight (the file
   explains each line). `TEST` is a second installed kernel that has GPU
   modules if there is one, else the current kernel.
2. Write `update-records/<date>-<spark>-allowed-step1.txt`: one
   "package version" per line, every `Inst` line of the read-only plan
   `apt-get -s -o Debug::NoLocking=1 install <the TARGETS line of segB.sh>`.
   `staged/allowed-step1.example.txt` is 2026-12-18's. segB refuses a list
   holding any version other than the go line's kernel or driver.
3. Copy `staged/*.sh`, the filled `run.env` and `allowed-step1.txt` to
   `~/spark-run/` on that Spark, and check them there with sha256sum.

The owner's one hand step per Spark (name the window, one line):
`sudo bash ~/spark-run/sudo-rule.sh install`. It checks the rule with visudo,
schedules its own removal 8 hours later (it survives restarts) and touches
no other sudo file. From here Claude runs the segments with
`sudo bash ~/spark-run/<segment>.sh`, and the owner need not stay.

The run, on that Spark:
1. `sudo apt-get update`, then the read-only plan again. It must still match
   the go line and `allowed-step1.txt`; if not, stop before segment A.
2. Workloads down on this Spark (step 3).
3. `segA.sh`: fences (a hold on every package), keeps the current kernel as
   the standing choice, proves the one-time start by restarting once into
   `TEST`. Check after: it came back on `TEST`, `next_entry` is empty,
   `saved_entry` is still the current kernel.
4. `segB.sh` (step 1, kernel and driver only): saves the way-back copies,
   checks apt's plan against the allowed list, installs, simulates the way
   back, sets the one-time start into the new kernel, restarts.
5. Check the trial start. All must hold:
   - back on Wi-Fi and the network by itself (give it 10 minutes);
   - `uname -r` is the new kernel; `nvidia-smi` sees the GPU on the driver;
   - the kernel log has the same old lines as before and no Xid, Oops, AER
     fault or Wi-Fi driver error (mt7925e on these boxes); NVRM shows only
     its load line;
   - the cable pings both ways at 1472 bytes without fragmenting;
   - `wifi-rejoin.timer` is active, if the watchdog is installed.
   Then watch 15 minutes: same start time, Wi-Fi connected, no new error.
   If Wi-Fi is not back in 10 minutes: reach the Spark over the cable from
   the other one, save the journal of the failed start, restart it (it lands
   on the old kernel) and run `undo1.sh`. If the cable cannot reach it
   either: tell the owner in one line to unplug it, wait 10 seconds and plug
   it back in. Stop the run.
6. `segC.sh`: the new kernel becomes the standing choice; one normal
   restart; repeat the short check. If its log says grub.cfg "differs beyond
   the kernel entries", read the difference now, while sudo still works.
7. `segD.sh` (steps 2 to 4). It waits for Claude between steps:
   - step 2, Tailscale: check the same name, addresses, key expiry, peers
     and `tailscale debug prefs`; reachable from the operator machine; the
     Sparks reach each other over the tailnet and the cable. Then
     `touch ~/spark-run/gates/go-step2` (or `undo-step2`).
   - step 3, the network manager: the script restarts it and times Wi-Fi
     coming back. Where the `wifi-rejoin` watchdog is installed, it then
     disconnects Wi-Fi by hand to prove the watchdog rejoins within
     3 minutes; without the watchdog it skips that proof and says so.
     Check the log and the network, then `go-step3` (or `undo-step3`).
   - step 4, netplan: files copied aside and hashed, installed, restart.
8. `segE.sh`: the netplan files are byte-for-byte the same (else it undoes
   step 4), and the fences go back exactly as found. Check every address is
   the same as before (only tailscale0's fe80 address changes by itself).
9. Workloads back on this Spark (step 5). On A, then watch 30 minutes with
   the workloads loaded. Clean: go to B. Not clean: stop, report.

A failed check: undo that one step (`undo1.sh` for step 1; `undo-step2` or
`undo-step3` at the gate; `segE.sh` undoes step 4 by itself), confirm the
Spark is healthy, stop the whole run, report. Never go on to the next step
or the other Spark.

End of the run, both Sparks: the final check (kernel and driver as approved;
Wi-Fi, network, cable, watchdog if installed; no new kernel or GPU errors;
`dpkg --audit` empty; no restart pending; holds as found; free disk). Do
every check that needs root first. Then
`sudo bash ~/spark-run/sudo-rule.sh remove` on each, and prove it:
`sudo -k; sudo -n true` says a password is required, the expiry timer is
gone, the sudo files match their hashes from before.
`~/spark-run`, `/var/log/spark-run-*` and the way-back copies in
`/var/backups/spark-run-<DAY>` stay on the Sparks until the owner says delete.

## 5. Workloads back

Bring back what ran on that Spark before, with the owner's own start
commands from `workloads.md`:
- start each thing detached, so a dropped window cannot stop it halfway
  (`setsid nohup ... > log 2>&1 &`);
- its own checks must pass (the health address answers, one real request
  gets a real reply);
- take the step 3 readings again and compare;
- a workload across both Sparks comes back only when both Sparks match.
If something does not come up: quote its log, try no fixes, leave the update
in place, report.

## 6. Record

lane1, lane3: put the checks and the step 3 / step 5 comparison at the top of
`update-records/<date>-<spark>-after.md`. lane2: one `<date>-run.md` for
both Sparks in the shape of `examples/2026-12-18-run.md` beside this file
(before; each Spark step by step with its way back and its check; the
workloads; the final check; the sudo rule's times and proof; left out and
why; not verified). Note the new kernel and driver wherever the owner pins
versions. Report in this shape: two plain lines, one line per proof, "Needs
your hand", what went wrong in the tool's own words, what was not verified.

## Learnt on 2026-12-18 (kernel 6.17.0-1029 to 7.0.0-1027, driver 580.173.02 to 580.196.07)

- A held package shows as `hi`, not `ii`: a check for "installed" must
  accept both (fixed in `segB.sh`).
- The sudo rule's own expiry timer looked like "another run going" (fixed in
  `lib.sh`).
- If the operator machine is Windows with WSL: a command with `$(...)` sent
  through WSL is expanded on Windows before it reaches the Spark, so send it
  with `wsl -e ssh ...`. A file saved by PowerShell starts with a byte-order
  mark: strip it before comparing files.
- The second Spark had no second kernel with GPU modules, so its one-time
  proof pointed at the current kernel; the menu still read and cleared the
  choice.
- The second Spark's grub.cfg note in segment C was not read on the day: the
  sudo rule was already gone. Hence "root checks first" above.
- Kernel 7.0 prints new start-up errors for parts this box does not use
  (`mtk_pwrap`, `mtk-spi`, `sof-audio ... pwrap probe failed`). Expected.
- `nvidia-spark-grub-kho` (adds `kho=off` to the kernel command line) was
  left out because it changes how the Spark starts. Its description says
  kernel 7.0 without it can break RoCE and NCCL jobs across both Sparks
  under memory pressure. Raise it with the owner before any two-Spark
  workload runs on 7.0.
- On the new stack one vLLM-served model's KV pool came up about 7 % smaller
  with the same settings (916,036 tokens against 990,213). One reading, one
  box, not repeated.
- Never in that run, still as they were: about 630 ordinary packages
  (lane1's), systemd, the DGX OTA meta package (26.04.1, offered 26.09.3),
  firmware.
