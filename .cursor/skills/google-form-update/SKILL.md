---
name: google-form-update
description: >-
  Adds or re-processes monthly Google Form event submissions from a spreadsheet
  URL or CSV export. Use when the user shares a Google Form / Google Sheets
  link, a monthly responses CSV, or asks to re-process late form updates.
  Spreadsheet listings are flagged source: google-form.
---

# Google Form spreadsheet update

Monthly form responses live in a Google Sheet whose URL changes each month.
Configured months are listed in `source/_data/google_form_sheets.yml`.

This workflow **does not** restart `script/jekyll-serve` and **does not** use
the browser unless the sheet cannot be downloaded and a CSV export is needed.

## First action

1. If the user pasted or uploaded a CSV, save it as
   `google-form/YYYY-MM.csv`, point that month at the file in
   `source/_data/google_form_sheets.yml`, and import with `--csv`.
2. If the user pasted a Sheets URL, add or update the month in
   `source/_data/google_form_sheets.yml`, then import with `--sheet`.
   If the sheet requires Google sign-in, ask for a CSV export.
3. If the user says to re-process a month, run the importer again for that
   month. Re-running updates existing `google-form` events and does not
   duplicate dates.

Do not add `source` to events that were already in the repo.

## Import

From the repo root:

```bash
PS1='> ' zsh --no-rcs -c './script/import-google-form --month 2027-01'
```

Or with a CSV export when the sheet requires sign-in:

```bash
PS1='> ' zsh --no-rcs -c './script/import-google-form --csv google-form/2027-01.csv'
```

Use `--dry-run` first when the sheet is unfamiliar.

The importer:

- matches existing groups only (does not create groups)
- matches an existing venue on that group
- sets `location` to `tba` or `tbc` when the venue contains either word
- writes `source: google-form`
- updates a same-day `google-form` event on re-process
- leaves Discord, GitHub, and unmarked events unchanged and reports the conflict
- sets the group's `last_event_notification` to the import date and extends
  matching recurring series to eight weeks after that date

If a row cannot be matched, ask what to do with that row before changing the
directory. Offer:

- create a new group
- add it to a named existing group
- create a message to raise in Discord

Do not invent a group or venue until the user chooses.

## Discord pastes

If the user instead pastes a Discord message, follow
`.cursor/skills/club-discord-update/SKILL.md` and set `source: discord-channel`.

## Validate

```bash
PS1='> ' zsh --no-rcs -c './script/cursor-events-check'
```

## Finish

Cloud Agents commit and push. Local interactive agents do not commit; give one
commit command for the spreadsheet batch.

PR titles and bodies use present tense imperative, and markdown-link each
club/group name to `https://botc-events.uk/clubs/{group_id}/`.
