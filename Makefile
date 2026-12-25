# 手元の環境。`make` だけで、使えるコマンドの一覧が出る。
.DEFAULT_GOAL := help
.PHONY: help setup up down reset check
SERVICES := api front websocket

help:
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{ printf "make %-6s %s\n", $$1, $$2 }'

setup: .env up ## 環境を作って起動する。最初はこれだけでよい

up: check ## 起動し、使えるようになるまで待つ
	@echo "起動しています。初回は数分かかります"
	@docker compose up --build --detach --wait --wait-timeout 900 $(SERVICES) || { docker compose logs --tail 30 $(SERVICES); exit 1; }
	@echo "使えます: https://localhost:4000 （証明書の警告は、手元用なので進んでよい）"

down: ## 止める。データは残る
	@docker compose down

reset: ## 止めて、手元のデータを消す。次の up で作り直す。.env は残る
	@docker compose down --volumes

.env:
	@cp .env.example .env
	@echo ".env を作りました"

check:
	@test -f .env || { echo "先に make setup を動かしてください"; exit 1; }
	@blank=$$(sed -n 's/^\([A-Z_]*\)=.*/\1/p' .env.example | while read -r name; do grep -q "^$$name=[^[:space:]]" .env || echo "  $$name"; done); \
		test -z "$$blank" || { printf '.env に次の値を書いて、もう一度同じコマンドを動かしてください\n%s\n' "$$blank"; exit 1; }
	@docker info > /dev/null 2>&1 || { echo "Dockerを起動してから、もう一度動かしてください"; exit 1; }
