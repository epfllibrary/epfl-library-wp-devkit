SHELL := /bin/bash

.DEFAULT_GOAL := help

help: ## Affiche l'aide
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-14s\033[0m %s\n", $$1, $$2}'

.PHONY: up down ps logs bootstrap clone init install uninstall reset fix-perms restart

bootstrap: ## Prépare les dossiers nécessaires
	mkdir -p data/db data/wp

clone: bootstrap ## Clone le plugin et le theme (si dossiers absents)
	[ -d plugins/wp-plugin-epfl-library/.git ] || git clone https://github.com/epfllibrary/wp-plugin-epfl-library.git plugins/wp-plugin-epfl-library
	[ -d themes/wp-theme-2018/.git ] || git clone https://github.com/epfl-si/wp-theme-2018.git themes/wp-theme-2018

up: bootstrap ## Démarre Docker (DB uniquement)
	docker compose up -d db

init: clone ## Initialise WordPress (thème + plugin + polylang + langues)
	docker compose run --rm wpcli
	docker compose up -d wordpress

install: up init ## Install complète (up + init)

fix-perms: ## Reprend la possession de ./data (utile sous WSL)
	sudo chown -R $(USER):$(USER) data || true

restart: ## Restart containers
	docker compose restart

down: ## Stoppe les services
	docker compose down --remove-orphans

uninstall: ## Supprime tout (containers + data) et recrée dossiers vides (WSL-friendly)
	docker compose down -v --remove-orphans
	sudo rm -rf data/wp data/db
	mkdir -p data/wp data/db
	sudo chown -R $(shell id -u):$(shell id -g) data
	sudo chmod 0777 data/wp data/db

reset: uninstall install ## Reset complet
