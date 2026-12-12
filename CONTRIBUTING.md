# Contributing

This repository contains one OpenTofu module family. The root and all four
building blocks ship together. Existing Terraform consumers can keep the
[Terraform Registry source](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest).
Coding agents should read [AGENTS.md](AGENTS.md).

## Local development setup

Use OpenTofu `1.13.11` (the CI version), [tflint](https://github.com/terraform-linters/tflint),
[terraform-docs](https://terraform-docs.io), [shellcheck](https://www.shellcheck.net),
Python 3, Node.js 24, [pre-commit](https://pre-commit.com) and the GitHub CLI
(`gh`).

```sh
git clone https://github.com/Jaws-Platform/terraform-aws-jaws-private-site.git
cd terraform-aws-jaws-private-site
npm ci                                                            # commitlint
pre-commit install --hook-type commit-msg --hook-type pre-commit  # local hooks
```

The `commit-msg` hook runs commitlint locally. The `pre-commit` hooks run
`tofu fmt`, `tofu validate`, `tflint` and `terraform-docs`. They are
conveniences only; **CI is the authoritative check**.

Run the full CI suite locally before opening a pull request:

```sh
scripts/check.sh                   # everything
scripts/check.sh modules/<name>    # one module and its examples
```

No cloud credentials are needed. Tests use `tofu test` with mocked
providers, and nothing in this repository ever runs `tofu apply`.

## Commits

Each commit message is a **single-line** Conventional Commit with a type and a scope:

```
type(scope): subject
```

- At most 100 characters, with an imperative, lowercase subject and no trailing period.
- Types: `feat`, `fix`, `perf`, `revert`, `docs`, `refactor`, `test`, `build`, `ci`, `style`, `chore`: the same set in every repository.
- The scope is required: exactly one of the scopes below. A change that spans two is two pull requests, or takes the scope it is mostly about.
- Breaking changes are marked with `!`, for example `feat(hosted-zone)!: rename an output`.
- The **only** content allowed after the header is a blank line followed by `Co-authored-by: Name <email>` trailers, in any letter case. No body text. Details belong in the pull request description.

commitlint enforces this: `@commitlint/config-conventional` plus three local rules in `tools/commitlint/`. `only-coauthor-trailers` fails on any line after the header that is not blank or a `Co-authored-by` trailer, `single-scope` fails on a list such as `feat(a,b)`, and `subject-lowercase` requires a lowercase subject except in Dependabot's fixed `chore(deps): Bump ...`. The fixtures in `tests/commitlint/` show accepted and rejected messages; CI checks them, and lints the pull request title through the same config. The standard behind it is the [repository conventions](https://github.com/JWall-Engineering/repository-template/blob/main/repository-conventions.md).

### Scopes

Every commit names exactly one of this repository's scopes. They are `SCOPES` in `commitlint.config.mjs`; this table mirrors it, in the same order, and `npm test` fails if they drift. Adding, renaming or removing a scope goes through a pull request like any other change.

| Scope | Covers |
| --- | --- |
| `site-bucket` | The `site-bucket` module in `modules/site-bucket` |
| `distribution` | The `distribution` module in `modules/distribution` |
| `user-pool` | The `user-pool` module in `modules/user-pool` |
| `sign-in-function` | The `sign-in-function` module in `modules/sign-in-function` |
| `examples` | The examples in `examples/` and the root module that composes the modules |
| `repo` | README, CONTRIBUTING, AGENTS, commitlint, the PR and issue templates, and repository tooling |
| `deps` | Dependency updates, mostly Dependabot's |
| `release` | Release Please's release pull requests and its config |

## Pull requests

- After the initial scaffold commit, **every change reaches `main` through a
  pull request**. Direct pushes are blocked.
- Merges are **squash or rebase only**. No merge commits; history is linear.
- The **title must be a valid commit header**, scope included, because a squash merge
  uses it as the commit message. Release Please's pull requests are titled
  `chore(release): release X.Y.Z`, and Dependabot's `chore(deps): Bump ...`.
- Fill in every section of the one template, `.github/pull_request_template.md`
  (Summary, Why, Changes, Verification, Checklist). Write "n/a" rather than
  deleting one. For a fix, Why names the bug, its root cause and how to reproduce it.

CI runs these jobs on every pull request, and all of them are required on
`main`:

| Job | Checks |
|---|---|
| `commitlint` | Every commit in the range `base..head`, so rebase-merged commits are all checked |
| `pr-title` | The title passes the same commitlint config as a commit, scope included |
| `commitlint-rules` | `npm test`: unit tests for the local rules, the scopes table and the edge function's JavaScript, and the fixture messages |
| `sign-in-function` | `node --test "modules/sign-in-function/function/*.test.mjs"`: the unit tests of the Lambda@Edge function's JavaScript |
| `fmt` | `tofu fmt -check -recursive` |
| `terraform` | Every module passed its `opentofu (<module>)` job with `init -backend=false`, `validate`, `tflint`, `tofu test`, the terraform-docs diff, the tests of any script the module ships, and the module's examples |

The module list is discovered from the tree (`scripts/list-modules.sh`), so
adding a module needs no workflow change.

## Issues

Open issues from the forms: **Bug**, **Feature** or **Task**. Blank issues are off.

## Module standards

- **Layout.** The repository root is a module, and each building block is
  `modules/<name>/` with `main.tf`, `variables.tf`, `outputs.tf`,
  `versions.tf`, `README.md`, `examples/basic/` and `tests/`. Whole-scenario
  examples live in `examples/<name>/` at the root, where the registry lists
  them.
- **Versions.** `required_version = ">= 1.11"`, and each provider pinned to a
  compatible range in `versions.tf`. The root CI job checks the committed
  provider lock read-only. Refresh it intentionally with
  `tofu providers lock -platform=linux_amd64 -platform=darwin_arm64`.
  Callers maintain their own provider locks. The mock suite targets OpenTofu.
  Use computed values for mock defaults and omit Terraform's
  `override_during`, which OpenTofu rejects.
- **Providers.** Modules never configure a provider; the caller does.
- **Inputs.** Every input has a `description` and a `type`, and a `validation`
  block wherever the value has a known shape. Error messages say what to
  change.
- **Names.** Nothing is named after one organisation. Names come from inputs
  (`name`, `name_root`, `project`) with no organisation-specific default.
- **Tags.** Every resource-creating module tags its resources with
  `Component = "<module-name>"` and, where the resource has a name, `Name`.
  All other tags come from the caller's provider `default_tags`; modules never
  take a tag map. Sub-resources that do not inherit `default_tags` are tagged
  explicitly, and a test pins it.
- **Scripts.** Scripts a module installs live in `files/`. Python scripts ship
  `files/test_*.py` (stdlib `unittest`) and shell scripts must pass
  `shellcheck`; CI runs both.
- **Documentation.** Each `README.md` opens with what the module creates and
  why, shows a usage snippet, and ends with the terraform-docs reference
  between the `BEGIN_TF_DOCS` and `END_TF_DOCS` markers. Regenerate it with
  `terraform-docs --config .terraform-docs.yml <module directory>`; CI fails
  if the committed reference differs. Links are absolute, because the registry
  does not resolve relative ones.
- **Tests.** `tofu test` with mocked providers, in `tests/*.tftest.hcl`.

## Releases and versioning

Releases are managed by [Release Please](https://github.com/googleapis/release-please).

- One version for the whole repository (`release-type: simple`), tagged
  `vX.Y.Z`. Release Please owns `CHANGELOG.md` and `version.txt`; nobody edits
  them by hand.
- On every push to `main`, the `release-please` workflow opens or updates a
  release pull request authored by `jaws-platform-release-bot[bot]`, a GitHub
  App owned by the `Jaws-Platform` organization and installed on its
  repositories only (Contents and Pull requests, read and write). Its
  credentials, `RELEASE_BOT_CLIENT_ID` and `RELEASE_BOT_PRIVATE_KEY`, are
  secrets of the repository's `release` environment, which deploys from
  `main` only. CI runs on it like any other pull request.
- **Merging the Release Please pull request is the deliberate, human-reviewed
  act that releases a version.** Nobody creates tags by hand.
- Usage snippets in the READMEs and examples pin the current version on lines
  marked `# x-release-please-version`, which Release Please rewrites.

### Register a family once

Check the [versions endpoint](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions)
and [existing submissions](https://github.com/opentofu/registry/issues?q=jaws-private-site)
first. For an unlisted family, submit `Jaws-Platform/terraform-aws-jaws-private-site`
through the [Submit new Module form](https://github.com/opentofu/registry/issues/new?template=module.yml&labels=module%2Csubmission&title=Module%3A+).
The registry creates the catalog PR. Each new submodule under `modules/`
shares the listing and the release tag. Later releases need no new form.

### Verify each release

From the repository root with the reviewed tag fetched, run

```sh
python3 scripts/verify-registry.py "$VERSION" "$REVIEWED_COMMIT"
```

Supply the exact version without `v` and the independently reviewed full
commit ID. The script checks the local tag, downloads each entry point in
a fresh directory with `tofu get`, and checks its source, version, path and
complete file digest, including dotfiles. Save the digest with the consumer
pin. The provider lock covers providers only. Also test the
[complete example](examples/complete/README.md) against the indexed release
before updating a caller. Keep the previous pin if either check fails.

Pin the same version on each module call.

```hcl
source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/<name>"
version = "X.Y.Z"
```

### Semver policy

The version is derived from commit types:

| Change | Commit type | Bump |
|---|---|---|
| Any breaking change to a module's inputs or outputs (rename, remove, change a type or default, change a resource name that forces replacement) | `feat!` / `fix!` | major (minor while `0.x`) |
| New module, new optional input, new output | `feat` | minor |
| Behaviour fix that keeps inputs and outputs compatible | `fix` | patch |
| `docs`, `chore`, `ci`, `refactor`, `test`, `style`, `build` | no release on their own |

While the library is on `0.x`, a breaking change bumps the minor version
(`bump-minor-pre-major`). Breaking changes must still be marked `!` so the
changelog calls them out.

## Repository settings

`scripts/apply-repo-settings.sh` applies the settings through the GitHub API:

- Squash and rebase merges only; squash commits use the pull request title and
  a blank body. Head branches are deleted after merge.
- A ruleset on `main` requires a pull request, squash or rebase merges, every
  CI job as a status check and linear history, and blocks force pushes and
  deletion, with no bypass actors.
