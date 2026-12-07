# Fixtures

Files ending in `-real.txt` were captured read-only from a MacBook Pro (Apple M1 Max, macOS 26.5) with `pmset -g`, `pmset -g batt`, `pmset -g therm`, `ioreg -r -n AppleSmartBattery`, `ioreg -r -k AppleClamshellState -d 4` and `sysadminctl -screenLock status`. Serial numbers, UUIDs, registry ids, process ids and long binary blobs were removed or zeroed.

Every other file is a hand-made variant of those, or of the `powermetrics --samplers thermal` format: other battery temperatures and charges, each thermal pressure level, a closed lid, a desktop with no battery or lid, a UPS, Intel `pmset -g therm` output (speed limits and warning levels), garbled output and screen-lock delays.

The fakes in `test/fakes` answer from copies of these files; `reads` in `test/helper.bash` chooses which.
