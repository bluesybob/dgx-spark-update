# dgx-spark-update

**A Claude Code skill that updates a pair of DGX Sparks one step at a time, and
saves a way back before every risky step.**

I use it on two Sparks that sit on Wi-Fi, where an update that goes wrong can
take a box off the network. Claude Code drives it over ssh from a third
machine. I approve the exact versions first, and it stops at the first failed
check.

## It has updated two Sparks once, and that one run is all the proof there is

- **Boxes:** two ASUS Ascent GX10 (GB10, DGX OS 7 on Ubuntu 24.04), on Wi-Fi,
  joined by one ConnectX-7 cable, both on Tailscale.
- **Date:** 18 December 2026.
- **What moved:** kernel 6.17.0-1029-nvidia to 7.0.0-1027-nvidia, GPU driver
  580.173.02 to 580.196.07, Tailscale 1.104.6 to 1.106.6, NetworkManager to
  1.46.0-1ubuntu2.9, netplan to 1.1.2-8ubuntu1~24.04.3.
- **Result:** both Sparks came back healthy. The full record, step by step,
  is in [`spark-update/examples/2026-12-18-run.md`](spark-update/examples/2026-12-18-run.md).

What that run leaves unproven:

- The scripts in `staged/` are that day's scripts with the versions, the
  login and the Wi-Fi names moved into a settings file, plus two fixes made
  afterwards. In this exact form they have not run yet.
- The way back for the kernel step was planned by apt in a simulation on both
  Sparks. It has never run for real.
- lane1 (ordinary packages) has only been rehearsed. lane3 (firmware) has
  never run.
- A single Spark, wired Sparks, NVIDIA's own DGX Spark, other partner boxes
  and a setup without Tailscale are all untested.

## NVIDIA recommends the DGX Dashboard, and this skill is a slower road for people who want to approve each step

NVIDIA's guide says to use the DGX Dashboard for all system updates:
[OS and Component Update Guide](https://docs.nvidia.com/dgx/dgx-spark/os-and-component-update.html).
That is the supported path, and it takes everything on offer in one go.

This skill splits the update into small steps, shows what each one would
change, and waits for a yes by exact version. It is a personal project with
no link to NVIDIA or ASUS.

## Nothing installs until you approve the exact versions

The skill takes one word:

- `preflight` only reads. It lists the kernel, driver, firmware, holds and a
  simulated upgrade sorted into five groups, for both Sparks.
- `lane1` updates ordinary packages that cannot cut a Spark off the network
  or change how it boots.
- `lane2` updates the kernel and its matching driver, then Tailscale, then
  the network manager, then netplan. One step at a time.
- `lane3` updates firmware through `fwupdmgr`. Firmware has no way back.

A lane runs only on a "go" line that names the versions the preflight showed.
The scripts compare apt's plan with that line and change nothing if apt
offers anything else.

Two rules are fixed. The GPU driver stays on 580.x, and any 590 or newer on
offer stops the run. An NVIDIA module built by DKMS stops it too.

## Every risky step saves its own way back first

- **Copies of the old packages.** Each package a step replaces is rebuilt
  from its installed files and checked against the package's own checksums,
  because Ubuntu's archive keeps only the newest 580 driver.
- **A one-time trial start.** The new kernel starts once while the old kernel
  stays the standing choice. A failed start or a power cut lands back on the
  old kernel.
- **Fences.** Every other package is held for the length of the run, and the
  holds go back exactly as they were found.
- **One Spark at a time.** The second Spark is touched only when the first
  has passed every check. The Spark that is not being updated, and the cable
  between the two, are the back door to the one that is.
- **A check between steps.** Claude checks the network, the GPU and the
  kernel log after each step. A failed check undoes that one step and stops
  the whole run.

## It needs sudo without a password for a few hours, and takes that away again by itself

For lane2 you run one command with your own password on each Spark:
`sudo bash ~/spark-run/sudo-rule.sh install`. It adds one temporary rule for
your login, checks it with visudo, and schedules its own removal 8 hours
later, which survives restarts. The run removes the rule at its end and
proves it is gone. Read [`spark-update/staged/sudo-rule.sh`](spark-update/staged/sudo-rule.sh)
before you run it.

## Setting it up is a folder copy and two small files

1. Copy the `spark-update` folder into `.claude/skills/` in the project you
   run Claude Code from, or into `~/.claude/skills/`.
2. In that folder, copy `site.env.example` to `site.env` and fill in the
   login, the two hostnames, the cable address and the Wi-Fi names.
3. Copy `workloads.example.md` to `workloads.md` and write down how your
   models are stopped and started. The skill never guesses that.
4. Check that ssh works without a password prompt from your machine to
   Spark B, and from Spark B to Spark A over the cable.
5. In Claude Code, type `/spark-update preflight`. It only reads.

## The Wi-Fi watchdog is an optional extra, and the network step tests it only where it is installed

[`wifi-rejoin/`](wifi-rejoin/) is a small timer that brings a Spark back onto
its Wi-Fi when NetworkManager gives up. The update's network step disconnects
Wi-Fi by hand to prove the watchdog works. Without the watchdog it skips that
proof and says so.

## Use it at your own risk

MIT licence, no warranty. It changes kernels, drivers and network packages on
your machines. Read the scripts before you run them. If your setup differs
from the one described above, treat every step as untested.
