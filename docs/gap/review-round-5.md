# Review round 5 of 2.0 with three reviewers (2026-12-24, reviewed the change 35372f9..b6cda1c)

FINDINGS: none, from data safety, screens and copy, and settings and state. All three read the code only.

One note that is not a defect: while "Wi-Fi only" is on and the network is metered, `_reload` reads the local and remote asset lists a second time on each poll tick. No slowdown has been measured.
