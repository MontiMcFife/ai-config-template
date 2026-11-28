---
name: example-skill
description: >-
  Vorlage für einen gemeinsamen Skill (Agent-Skills-Standard). Funktioniert
  identisch in Antigravity (CLI & Desktop-App) und Claude Code. Kopiere diesen
  Ordner ohne führenden Unterstrich (z. B. skills/mein-skill/), um ihn aktiv zu
  synchronisieren.
---

# Beispiel-Skill (Vorlage)

Dieser Ordner beginnt mit einem Unterstrich (`_example-skill`) und wird daher
vom Sync-Skript absichtlich **ignoriert**.

## So erstellst du einen echten Skill

1. Kopiere diesen Ordner nach `skills/<dein-skill-name>/`.
2. Passe im YAML-Frontmatter `name` (Kleinbuchstaben mit Bindestrich) und eine
   klare `description` an – daran erkennen Antigravity und Claude Code, wann der
   Skill geladen werden soll.
3. Optional kannst du Unterordner wie `references/` oder `scripts/` hinzufügen.
4. Führe `.\scripts\sync.ps1` aus (oder warte auf den nächtlichen Sync).
