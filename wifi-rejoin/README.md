# wifi-rejoin: a Spark rejoins its Wi-Fi by itself

**A Spark on Wi-Fi can lose its network and stay off it until someone types a
command at the box. This small watchdog brings it back within a few minutes.**

It is optional. The `spark-update` skill works without it. Where it is
installed, the skill's network step tests it.

## The Wi-Fi got stuck three times in three months, and NetworkManager stopped trying

On two ASUS Ascent GX10s behind a Wi-Fi extender, in September and November
2026:

- The extender went away for a while, and the Spark's Wi-Fi never came back
  by itself.
- wpa_supplicant logged "Reject scan trigger since one is already pending",
  the network list stayed empty, and NetworkManager stopped trying.
- One outage lasted 11 hours. `sudo nmcli connection up <name>` brought
  the Spark back in 3 seconds.
- One Spark got stuck twice, the other once (96 minutes), with the same log
  line.

## A timer checks once a minute and reconnects after two missed checks

`wifi-rejoin.sh` runs once a minute, as root:

- Wi-Fi connected: reset the counter and exit.
- Not connected on 2 checks in a row: `nmcli --wait 60 connection up <CONN>`,
  again on every check after that until it is connected.
- Not connected on 5 checks in a row: once per outage,
  `systemctl restart wpa_supplicant`, then the same connection up.

Each action writes one line to the journal under the tag `wifi-rejoin`, and so
does the first connected check after an outage.

## It touches nothing else on the box

It never reloads the Wi-Fi driver, never reboots, never restarts
NetworkManager, and changes no NetworkManager or power-save setting. Its
counter is `/run/wifi-rejoin.count`, gone at every boot.

## Each install was proved by pulling the Wi-Fi by hand, and a real stuck scan has not tested it yet

- 22 November 2026, both Sparks: `sudo nmcli device disconnect wlP9s9`, and
  the watchdog had Wi-Fi back in 117 s on one and 107 s on the other.
- 18 December 2026, both Sparks, on a new NetworkManager during an update
  run: back in 78 s on each.
- It has not yet been seen against a real stuck scan, and the wpa_supplicant
  restart (five missed checks) has never fired.

## Installing takes two names and one command

1. Open `wifi-rejoin.sh` and set the two lines at the top: `IFACE` (from
   `nmcli device`) and `CONN` (from `nmcli connection show`). `install.sh`
   refuses until `CONN` is set.
2. Copy this folder to the Spark and run:

```bash
sudo bash install.sh                            # install and start the timer
journalctl -t wifi-rejoin --no-pager | tail     # read what it has done
sudo bash uninstall.sh                          # remove it again
```

What goes where:

- `wifi-rejoin.sh` to `/usr/local/sbin/wifi-rejoin.sh`
- `wifi-rejoin.service` to `/etc/systemd/system/wifi-rejoin.service`
- `wifi-rejoin.timer` to `/etc/systemd/system/wifi-rejoin.timer`

`uninstall.sh` removes exactly those three files and the counter.
