-- supabase/tests/00_schema.sql
--
-- Schema mínimo para exercitar as views de inadimplência num Postgres
-- descartável. Contém só as colunas que as views de 20260813e realmente
-- referenciam, com os mesmos tipos de produção (conferidos via
-- information_schema).
--
-- Não é um espelho do banco: é o contrato de que as views dependem. Se uma
-- view passar a usar uma coluna nova, o teste quebra aqui — que é o lugar
-- certo para descobrir isso.

-- As migrations fazem GRANT/REVOKE para estes papéis, que existem no Supabase
-- mas não num Postgres limpo.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;

DROP TABLE IF EXISTS notificacoes_cobranca, acordos, historico_reajustes,
                     comprovantes, inquilinos, imoveis CASCADE;

CREATE TABLE imoveis (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  proprietario_id uuid NOT NULL,
  titulo          text,
  endereco_bairro text
);

CREATE TABLE inquilinos (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  imovel_id         uuid NOT NULL REFERENCES imoveis(id),
  nome_completo     text NOT NULL,
  telefone          text,
  data_inicio       date NOT NULL,
  data_fim          date,
  valor_aluguel     numeric NOT NULL,
  dia_vencimento    integer NOT NULL,
  multa_percentual  numeric,
  juros_percentual  numeric,
  status            text NOT NULL DEFAULT 'ativo'
);

CREATE TABLE comprovantes (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquilino_id    uuid NOT NULL REFERENCES inquilinos(id),
  imovel_id       uuid,
  mes_referencia  date NOT NULL,
  valor           numeric,
  valor_multa     numeric,
  valor_juros     numeric,
  situation       text,
  data_vencimento date,
  data_pagamento  date
);

CREATE TABLE historico_reajustes (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquilino_id   uuid NOT NULL REFERENCES inquilinos(id),
  data_reajuste  date NOT NULL,
  valor_anterior numeric NOT NULL,
  valor_novo     numeric NOT NULL,
  indice         text,
  percentual     numeric
);

CREATE TABLE notificacoes_cobranca (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquilino_id uuid NOT NULL REFERENCES inquilinos(id),
  estagio      integer,
  enviado_em   timestamptz
);

CREATE TABLE acordos (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquilino_id uuid NOT NULL REFERENCES inquilinos(id),
  status       text
);
