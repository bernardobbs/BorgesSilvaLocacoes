#!/usr/bin/env bash
# supabase/tests/run.sh
#
# Roda os testes das views de inadimplência contra um Postgres descartável.
#
#   DATABASE_URL=postgres://...  supabase/tests/run.sh
#
# O ponto central: as views NÃO são redefinidas aqui. O script carrega a
# migration de produção (20260813e_valor_vigente_por_competencia.sql), que é
# a definição autoritativa das quatro views. Se o teste trouxesse sua própria
# cópia do SQL, passaria a testar a cópia e deixaria a produção sem cobertura
# justamente quando as duas divergissem.

set -euo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIGRATIONS="$AQUI/../migrations"
VIEWS="$MIGRATIONS/20260813e_valor_vigente_por_competencia.sql"

: "${DATABASE_URL:?defina DATABASE_URL apontando para um Postgres descartável}"

if [ ! -f "$VIEWS" ]; then
  echo "ERRO: migration das views não encontrada em $VIEWS" >&2
  echo "Se ela foi renomeada, atualize o caminho neste script." >&2
  exit 1
fi

echo "--> schema de teste"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$AQUI/00_schema.sql"

echo "--> views (da migration de produção: $(basename "$VIEWS"))"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$VIEWS"

echo "--> casos de teste"
# -q silencia o ruído; as linhas "ok ..." vêm de RAISE NOTICE e aparecem.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$AQUI/10_inadimplencia.sql"
