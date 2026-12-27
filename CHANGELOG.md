# Changelog

This add-on follows semantic versioning.

## 0.5.2

No change to the public API.

- **An ad ID your game passes with `set_privacy()` is held back in more cases,** in which the radio's server already
  passed it to no ad partner. Where GDPR applies, the TC string must give consent for Purposes 1, 3 and 4 (it was Purpose
  1 alone), and GDPR now also applies wherever the radio says so for the player's country. GPP section IDs that name a US
  section (6 and up) or can't be read hold it back, with or without a GPP string, and so do a GPP string without them and
  a US privacy string that can't be read.
- **`gpp_sid` may also be joined by underscores** (`2_5`), the way consent tools store the section IDs. It was left out of
  the ad request before.
