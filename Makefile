# The dev version: "build/Write.md Native.app", with settings of its own, beside the real Write.md. In a Prokop
# worktree it is "build/Write.md Native <name>.app", with an identifier and settings of its own again, so the dev
# versions of several worktrees run side by side (scripts/dev-name.sh).
# Plain "make" lists the commands below; the text after each "##" is what the list shows.

NAME := $(shell ./scripts/dev-name.sh)
APP  := build/Write.md Native$(if $(NAME), $(NAME)).app
ID   := app.writemd.desktop.native-dev$(if $(NAME),.$(NAME))

.DEFAULT_GOAL := help
.PHONY: help dev build open quit test

help: ## Show this list
	@echo "Write.md, dev version"
	@echo
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{ printf "  make %-7s %s\n", $$1, $$2 }'

dev: build quit open ## Build, close the open dev version, open the new one

build: ## Build only
	./scripts/build-app.sh

open: ## Open the last build without building
	open "$(APP)"

quit: ## Close the open dev version, as Cmd+Q does
	@osascript -e 'if application id "$(ID)" is running then tell application id "$(ID)" to quit' 2>/dev/null || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "$(APP)/Contents/MacOS/" >/dev/null || break; sleep 0.5; done

test: ## Run all tests, with windows that never show on screen
	swift test --no-parallel
