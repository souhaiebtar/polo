# Versioning and Releases

Polo uses Semantic Versioning `MAJOR.MINOR.PATCH`, continuing the upstream
numbering (`18.8.5`). GitHub release tags are `vMAJOR.MINOR.PATCH` and the top
of `debian/changelog` always matches the latest version.

## Choosing the next version

Every push to `master` is released automatically by the
`.github/workflows/build-debian13.yml` workflow:

1. The workflow reads the latest `v*` tag and all commits since that tag.
2. It chooses the next version from the commit messages (Conventional Commits):
   - `BREAKING CHANGE:` in the body, or a `type!:` subject → **MAJOR**
   - `feat:` or `feat(scope):` → **MINOR**
   - everything else (`fix:`, `chore:`, `docs:`, `ci:`, `build:`, ...) → **PATCH**
   - an explicit `[bump:major]`, `[bump:minor]` or `[bump:patch]` in a commit
     message overrides the automatic choice.
3. `scripts/release.py bump` prepends the new entry to `debian/changelog`
   (one bullet per change) and updates `AppVersion` in `src/Common/Main.vala`.
4. The workflow commits the bump as
   `chore(release): vX.Y.Z [skip ci]`, creates and pushes tag `vX.Y.Z`,
   builds the `.deb` on Debian 13 (trixie), and publishes a GitHub Release
   whose body is the generated changelog and whose assets are the `.deb` files.

Example commit subjects:

- `feat: add image conversion dialog` → minor bump
- `fix: handle spaces in filenames` → patch bump
- `feat!: drop legacy config format` → major bump
- `chore: update translations [bump:minor]` → forced minor bump

## Manual release

For a manual release, update the changelog and tag:

```bash
python3 scripts/release.py bump      # updates debian/changelog, Main.vala, release_notes.md
git add debian/changelog src/Common/Main.vala
git commit -m "chore(release): vX.Y.Z"
git tag -a vX.Y.Z -m "Polo File Manager X.Y.Z for Debian 13 (trixie)"
git push origin HEAD:master vX.Y.Z
```

Pushing a `v*` tag runs the same release job and uses the top
`debian/changelog` stanza as the GitHub Release changelog.

## Files

- `debian/changelog` — single source of truth for the version and changelog.
- `src/Common/Main.vala` — `AppVersion` shown in the title bar and About box.
- `scripts/release.py` — version bump / release notes generator.
- `release_notes.md` — generated release body for the current run (gitignored).
