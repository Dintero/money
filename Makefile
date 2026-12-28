MODULE := $(shell jq -r .name package.json)
TARGETS := $(shell jq '.scripts | keys | @tsv' -r package.json)
PNPM ?= pnpm -s
NPM_PUBLISH_FLAGS ?= --access public

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@echo "Usage: make <target> [VAR=value ...]"
	@echo
	@echo "Targets:"
	@grep -hE '^[a-zA-Z0-9_-]+:.*## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*## "} {printf "  %-20s %s\n", $$1, $$2}'
	@$(foreach t,$(TARGETS),printf "  %-20s %s\n" "$(t)" "Run package.json script '$(t)'";)

node_modules: pnpm-lock.yaml pnpm-workspace.yaml package.json
	corepack enable pnpm 2>/dev/null || command -v pnpm >/dev/null
	$(PNPM) install --frozen-lockfile
	touch node_modules

.PHONY: dependencies
dependencies: node_modules ## Install dependencies

.PHONY: $(TARGETS)
$(TARGETS): node_modules
	$(PNPM) run $@ $(ARGS)

# Release the version in package.json unless tag v<version> already exists:
RELEASE_VERSION = $(shell jq -r .version package.json)
RELEASE_TAG = v$(RELEASE_VERSION)
GITHUB_API = https://api.github.com/repos/$(shell jq -r '.repository | if type == "object" then .url else . end' package.json | sed -E 's#^.*github\.com[:/]##; s#\.git$$##')
GH_CURL = curl --silent --show-error --oauth2-bearer "$$GITHUB_TOKEN" \
	-H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28"

.PHONY: publish
publish: node_modules ## Publish package.json version to npm (prepublishOnly builds it)
	npm publish $(NPM_PUBLISH_FLAGS) $(if $(findstring -,$(RELEASE_VERSION)),--tag next)

.PHONY: release
release: node_modules ## Publish package.json version to npm and create GitHub release, if not yet tagged (CI)
	@set -eu; \
	: "$${GITHUB_TOKEN:=$${GH_TOKEN:?GITHUB_TOKEN or GH_TOKEN must be set}}"; \
	status=$$($(GH_CURL) -o /dev/null -w '%{http_code}' "$(GITHUB_API)/git/ref/tags/$(RELEASE_TAG)"); \
	case "$$status" in \
		200) echo "$(RELEASE_TAG) is already released, nothing to do."; exit 0 ;; \
		404) ;; \
		*) echo "Unexpected HTTP $$status when checking for tag $(RELEASE_TAG)" >&2; exit 1 ;; \
	esac; \
	echo "Releasing $(RELEASE_TAG)"; \
	if npm view "$(MODULE)@$(RELEASE_VERSION)" version 2>/dev/null | grep -q .; then \
		echo "$(MODULE)@$(RELEASE_VERSION) is already on npm, skipping publish."; \
	else \
		$(MAKE) --no-print-directory publish; \
	fi; \
	jq -n --arg tag "$(RELEASE_TAG)" --arg sha "$$(git rev-parse HEAD)" \
		--argjson pre $(if $(findstring -,$(RELEASE_VERSION)),true,false) \
		'{tag_name: $$tag, target_commitish: $$sha, name: $$tag, prerelease: $$pre, generate_release_notes: true}' \
	| $(GH_CURL) --fail-with-body -X POST "$(GITHUB_API)/releases" -d @- \
	| jq -r '"Created release: \(.html_url)"'

# Usage: make bump-version [BUMP=patch|minor|major|prerelease|<x.y.z>]
BUMP ?= patch
.PHONY: bump-version
bump-version: ## Bump version in package.json [BUMP=patch|minor|major]
	@npm version $(BUMP) --no-git-tag-version
