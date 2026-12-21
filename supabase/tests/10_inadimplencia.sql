-- supabase/tests/10_inadimplencia.sql
--
-- Testes da lógica de inadimplência: v_parcelas_devidas e score_inquilinos.
--
-- Cada caso abaixo corresponde a um bug que chegou em produção este ano.
-- Nenhum deles seria pego por `tsc` ou pelo build: são erros de regra de
-- negócio em SQL, e é por isso que estes testes existem.
--
-- Determinismo: as views dependem de CURRENT_DATE, que não dá para congelar
-- sem extensão. Por isso as asserções usam competências de 2+ meses atrás,
-- cujo vencimento já passou qualquer que seja o dia de hoje — nada aqui muda
-- de resultado conforme a data em que o CI roda. Pela mesma razão nenhum caso
-- afirma coisa alguma sobre o mês corrente, cujo status depende do dia.

\set ON_ERROR_STOP on

-- Helper de asserção: falha o script inteiro com mensagem legível.
CREATE OR REPLACE FUNCTION assert_eq(descricao text, atual anyelement, esperado anyelement)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF atual IS DISTINCT FROM esperado THEN
    RAISE EXCEPTION 'FALHOU: %  (esperado=%, obtido=%)', descricao, esperado, atual;
  END IF;
  RAISE NOTICE 'ok  %', descricao;
END $$;

-- Primeiro dia do mês N meses atrás.
CREATE OR REPLACE FUNCTION mes(n int)
RETURNS date LANGUAGE sql IMMUTABLE AS
$$ SELECT (date_trunc('month', CURRENT_DATE) - (n || ' months')::interval)::date $$;


-- ===================================================================
-- CASO 1 — Inadimplência invisível
--
-- O bug central do ano. O sistema só grava comprovante quando um pagamento
-- é registrado, então o mês em que o inquilino não pagou não existia como
-- linha em lugar nenhum e nenhuma tela o detectava. Um contrato antigo sem
-- pagamento algum tem que produzir UMA parcela devida por competência
-- vencida, não zero e não só a do mês corrente.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo, endereco_bairro)
VALUES ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste', 'Centro');

INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel,
                        dia_vencimento, multa_percentual, juros_percentual, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111',
        'Sem Pagamento Nenhum', mes(6), 1000, 1, 10, 1, 'ativo');

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM v_parcelas_devidas
   WHERE inquilino_id = 'aaaaaaaa-0000-0000-0000-000000000001'
     AND mes_referencia <= mes(2);
  -- Competências de 6, 5, 4, 3 e 2 meses atrás: todas vencidas com certeza.
  PERFORM assert_eq('contrato de 6 meses sem pagamento gera as 5 parcelas antigas', n, 5);
END $$;

DO $$
DECLARE v numeric;
BEGIN
  SELECT valor INTO v FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000001' AND mes_referencia = mes(3);
  PERFORM assert_eq('valor da parcela sai do contrato', v, 1000::numeric);
END $$;

DO $$
DECLARE m numeric;
BEGIN
  SELECT valor_multa INTO m FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000001' AND mes_referencia = mes(3);
  PERFORM assert_eq('multa é 10% do aluguel', m, 100.00::numeric);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 2 — Mês pago no meio do histórico
--
-- Um comprovante 'billed' tem que remover só a sua competência. Quando a
-- lógica morava em comprovantes, pagar um mês fazia o inquilino sumir
-- inteiro da lista.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111',
        'Pagou Um Mes', mes(6), 1000, 1, 'ativo');

-- Pagou só a competência de 4 meses atrás.
INSERT INTO comprovantes (inquilino_id, mes_referencia, situation, valor, data_pagamento)
VALUES ('aaaaaaaa-0000-0000-0000-000000000002', mes(4), 'billed', 1000, mes(4));

DO $$
DECLARE tem boolean;
BEGIN
  SELECT EXISTS (SELECT 1 FROM v_parcelas_devidas
    WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000002' AND mes_referencia=mes(4))
  INTO tem;
  PERFORM assert_eq('mês pago sai da lista', tem, false);
END $$;

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000002' AND mes_referencia <= mes(2);
  -- 6,5,3,2 continuam devidas; só a 4 saiu.
  PERFORM assert_eq('os outros meses continuam devidos', n, 4);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 3 — Pagar o mês corrente não apaga o histórico
--
-- Reprodução exata do que aconteceu com o Bernardo: ao registrar o
-- pagamento do mês corrente, ele sumiu inteiro da lista de inadimplentes
-- apesar de dever 4 meses anteriores.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000003', '11111111-1111-1111-1111-111111111111',
        'Pagou So O Atual', mes(5), 1000, 1, 'ativo');

INSERT INTO comprovantes (inquilino_id, mes_referencia, situation, valor, data_pagamento)
VALUES ('aaaaaaaa-0000-0000-0000-000000000003', mes(0), 'billed', 1000, CURRENT_DATE);

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000003' AND mes_referencia <= mes(2);
  PERFORM assert_eq('pagar o mês corrente não zera o histórico', n, 4);
END $$;

DO $$
DECLARE s int;
BEGIN
  SELECT score INTO s FROM score_inquilinos
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000003';
  PERFORM assert_eq('quem deve 4 meses não é Excelente nem Bom', s <= 3, true);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 4 — Valor vigente por competência (reajuste)
--
-- A view usava o valor_aluguel ATUAL para todas as competências. No primeiro
-- reajuste, os meses anteriores passariam a ser cobrados pelo valor novo e a
-- dívida inflaria sozinha.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');
-- valor_aluguel = 1200 é o valor ATUAL, depois do reajuste.
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000004', '11111111-1111-1111-1111-111111111111',
        'Teve Reajuste', mes(6), 1200, 1, 'ativo');

-- Reajuste de 1000 -> 1200 aplicado no 1º dia de 3 meses atrás.
INSERT INTO historico_reajustes (inquilino_id, data_reajuste, valor_anterior, valor_novo, indice, percentual)
VALUES ('aaaaaaaa-0000-0000-0000-000000000004', mes(3), 1000, 1200, 'igpm', 20);

DO $$
DECLARE v numeric;
BEGIN
  SELECT valor INTO v FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000004' AND mes_referencia=mes(5);
  PERFORM assert_eq('competência anterior ao reajuste usa o valor antigo', v, 1000::numeric);
END $$;

DO $$
DECLARE v numeric;
BEGIN
  SELECT valor INTO v FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000004' AND mes_referencia=mes(2);
  PERFORM assert_eq('competência posterior ao reajuste usa o valor novo', v, 1200::numeric);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 5 — Contrato encerrado e data_fim
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');

INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000005', '11111111-1111-1111-1111-111111111111',
        'Encerrado', mes(6), 1000, 1, 'inativo');

INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, data_fim, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000006', '11111111-1111-1111-1111-111111111111',
        'Contrato Terminou', mes(6), mes(4), 1000, 1, 'ativo');

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000005';
  PERFORM assert_eq('inquilino inativo não gera parcela', n, 0);
END $$;

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000006' AND mes_referencia > mes(4);
  PERFORM assert_eq('nada é cobrado depois da data_fim', n, 0);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 6 — Score não pode premiar quem deve
--
-- O score partia de 100 e só subtraía a partir de campos que nunca tinham
-- valor: contava comprovantes 'expired' (nunca criados) e comparava
-- data_pagamento com data_vencimento, que é NULL nos registros gravados.
-- Resultado: todo inquilino nascia "Excelente pagador", inclusive um com
-- 156 dias de atraso.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');

-- Devedor pesado: 6 meses de contrato, nada pago.
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000007', '11111111-1111-1111-1111-111111111111',
        'Deve Tudo', mes(6), 1000, 1, 'ativo');

-- Bom pagador: pagou todas as competências vencidas, sempre no dia.
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-000000000008', '11111111-1111-1111-1111-111111111111',
        'Paga Tudo Em Dia', mes(6), 1000, 1, 'ativo');

INSERT INTO comprovantes (inquilino_id, mes_referencia, situation, valor, data_pagamento)
SELECT 'aaaaaaaa-0000-0000-0000-000000000008', g::date, 'billed', 1000, g::date
FROM generate_series(mes(6), date_trunc('month', CURRENT_DATE)::date, interval '1 month') g;

DO $$
DECLARE s int; lbl text;
BEGIN
  SELECT score, score_label INTO s, lbl FROM score_inquilinos
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000007';
  PERFORM assert_eq('quem deve 6 meses é Inadimplente crítico', s, 1);
  PERFORM assert_eq('rótulo do devedor', lbl, 'Inadimplente crítico');
END $$;

DO $$
DECLARE devidas int;
BEGIN
  SELECT count(*) INTO devidas FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000008';
  PERFORM assert_eq('quem pagou tudo não tem parcela devida', devidas, 0);
END $$;

DO $$
DECLARE s int; em_dia bigint;
BEGIN
  SELECT score, pagos_em_dia INTO s, em_dia FROM score_inquilinos
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-000000000008';
  -- data_vencimento NULL no comprovante: o vencimento efetivo tem que ser
  -- calculado a partir de mes_referencia + dia_vencimento, senão o pagamento
  -- não conta nem como pontual nem como atrasado — que era o bug.
  PERFORM assert_eq('pagamento com data_vencimento NULL conta como em dia', em_dia > 0, true);
  PERFORM assert_eq('quem paga tudo em dia é Excelente', s, 5);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 7 — Escopo por proprietário
--
-- As views não aplicam RLS, então expõem proprietario_id para as telas
-- filtrarem. Se a coluna sumir, as queries do app param de filtrar e passam
-- a mostrar dados de outra família sem erro nenhum.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Familia A'),
  ('22222222-2222-2222-2222-222222222222', '88888888-8888-8888-8888-888888888888', 'Familia B');

INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status) VALUES
  ('aaaaaaaa-0000-0000-0000-000000000009', '11111111-1111-1111-1111-111111111111', 'Da Familia A', mes(4), 1000, 1, 'ativo'),
  ('aaaaaaaa-0000-0000-0000-00000000000a', '22222222-2222-2222-2222-222222222222', 'Da Familia B', mes(4), 1000, 1, 'ativo');

DO $$
DECLARE n int;
BEGIN
  SELECT count(DISTINCT inquilino_id) INTO n FROM v_parcelas_devidas
   WHERE proprietario_id = '99999999-9999-9999-9999-999999999999';
  PERFORM assert_eq('filtro por proprietario_id isola a família', n, 1);
END $$;

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM v_inquilinos_inadimplentes
   WHERE proprietario_id = '88888888-8888-8888-8888-888888888888';
  PERFORM assert_eq('a view agregada também expõe o proprietário', n, 1);
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 8 — v_cobrancas_pendentes traz a parcela mais antiga
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-00000000000b', '11111111-1111-1111-1111-111111111111',
        'Varias Parcelas', mes(6), 1000, 1, 'ativo');

DO $$
DECLARE n int; mr date;
BEGIN
  SELECT count(*) INTO n FROM v_cobrancas_pendentes
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-00000000000b';
  PERFORM assert_eq('uma linha por inquilino', n, 1);

  SELECT mes_referencia INTO mr FROM v_cobrancas_pendentes
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-00000000000b';
  PERFORM assert_eq('é a competência mais antiga em aberto', mr, mes(6));
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 9 — v_inquilinos_inadimplentes agrega corretamente
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento,
                        multa_percentual, juros_percentual, status)
VALUES ('aaaaaaaa-0000-0000-0000-00000000000c', '11111111-1111-1111-1111-111111111111',
        'Para Agregar', mes(3), 1000, 1, 10, 1, 'ativo');

DO $$
DECLARE parcelas int; total numeric; soma numeric;
BEGIN
  SELECT parcelas_vencidas, valor_total_vencido INTO parcelas, total
    FROM v_inquilinos_inadimplentes WHERE id='aaaaaaaa-0000-0000-0000-00000000000c';
  SELECT count(*), sum(valor_total) INTO soma, soma FROM v_parcelas_devidas
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-00000000000c';

  PERFORM assert_eq('parcelas_vencidas bate com as linhas da view base',
                    parcelas,
                    (SELECT count(*)::int FROM v_parcelas_devidas
                      WHERE inquilino_id='aaaaaaaa-0000-0000-0000-00000000000c'));
  PERFORM assert_eq('valor_total_vencido é a soma das parcelas',
                    total,
                    (SELECT sum(valor_total) FROM v_parcelas_devidas
                      WHERE inquilino_id='aaaaaaaa-0000-0000-0000-00000000000c'));
END $$;
ROLLBACK;


-- ===================================================================
-- CASO 10 — A trava "quem deve hoje não pode ser Bom nem Excelente"
--
-- Regra de negócio explícita no score: os dois níveis superiores exigem
-- vencidos = 0, por melhor que seja a pontuação.
--
-- Este caso existe porque os outros não cobrem a trava. Um devedor pesado
-- cai para score 1 pela pontuação sozinha, com ou sem a regra — testar só
-- esse perfil deixa a trava sem cobertura. A faixa onde ela decide é
-- estreita: UMA parcela em aberto (-25) e poucos dias de atraso, que deixam
-- a pontuação em 65..75. Sem a trava isso vira "Bom pagador" (>=65); com
-- ela, "Pagador regular".
--
-- Construção: contrato começando há 2 meses, as duas competências antigas
-- pagas, restando só a do mês corrente com vencimento no dia 1. O atraso é
-- então (dia de hoje - 1), de 0 a 30 dias, o que mantém a pontuação na
-- faixa em qualquer data — exceto no próprio dia 1, quando a competência
-- ainda não venceu e o cenário não existe. Nesse único dia a asserção é
-- pulada, com aviso: é a única construção possível sem congelar o relógio.
-- ===================================================================
BEGIN;
TRUNCATE notificacoes_cobranca, acordos, historico_reajustes, comprovantes, inquilinos, imoveis CASCADE;

INSERT INTO imoveis (id, proprietario_id, titulo) VALUES
  ('11111111-1111-1111-1111-111111111111', '99999999-9999-9999-9999-999999999999', 'Casa Teste');
INSERT INTO inquilinos (id, imovel_id, nome_completo, data_inicio, valor_aluguel, dia_vencimento, status)
VALUES ('aaaaaaaa-0000-0000-0000-00000000000d', '11111111-1111-1111-1111-111111111111',
        'Deve Pouco E Recente', mes(2), 1000, 1, 'ativo');

-- Paga as duas competências antigas; sobra só a do mês corrente.
INSERT INTO comprovantes (inquilino_id, mes_referencia, situation, valor, data_pagamento)
VALUES ('aaaaaaaa-0000-0000-0000-00000000000d', mes(2), 'billed', 1000, mes(2)),
       ('aaaaaaaa-0000-0000-0000-00000000000d', mes(1), 'billed', 1000, mes(1));

DO $$
DECLARE s int; p bigint; ab bigint;
BEGIN
  SELECT score, pontos, vencidos INTO s, p, ab FROM score_inquilinos
   WHERE inquilino_id='aaaaaaaa-0000-0000-0000-00000000000d';

  IF ab = 0 THEN
    RAISE NOTICE 'pulado (hoje é dia 1: a competência corrente ainda não venceu) — trava do score';
  ELSE
    PERFORM assert_eq('cenário montado: exatamente 1 parcela em aberto', ab, 1::bigint);
    -- Se a pontuação cair abaixo de 65, a trava deixa de ser o fator decisivo
    -- e o caso perde o sentido: melhor falhar alto do que passar sem testar nada.
    PERFORM assert_eq('pontuação na faixa em que a trava decide (>=65)', p >= 65, true);
    PERFORM assert_eq('com parcela em aberto o score é no máximo 3, apesar dos pontos altos', s, 3);
  END IF;
END $$;

-- Invariante geral da regra, sobre todos os inquilinos da fixture.
DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM score_inquilinos WHERE vencidos > 0 AND score >= 4;
  PERFORM assert_eq('ninguém com parcela em aberto chega a Bom ou Excelente', n, 0);
END $$;
ROLLBACK;


\echo ''
\echo '================================================'
\echo ' Todos os testes de inadimplência passaram.'
\echo '================================================'
