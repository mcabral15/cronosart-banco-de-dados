-- 06_planejamento.sql
-- Data em que cada pedido precisa começar a ser produzido.
--
-- O TempoTotalProducao do pedido (em minutos, já com os 30% de margem) é mantido pelas
-- triggers do script 03. Aqui ele vira uma data: a partir do prazo de entrega, volto
-- no calendário quantos dias de trabalho a produção precisa.
--
-- Regras que usei:
--   - jornada de 8 horas (480 minutos) por dia de trabalho
--   - sábado, domingo e feriado nacional não contam como dia de trabalho
--   - a produção tem que terminar no dia útil anterior ao prazo, para dar tempo de embalar e entregar
--
-- Rode depois dos scripts 01 a 04, como root.

USE cronosart_db;

DROP FUNCTION IF EXISTS fn_data_inicio_producao;
DROP TABLE IF EXISTS feriado;

-- Feriados nacionais em que o ateliê não trabalha. Pontos facultativos (como o Carnaval)
-- ficaram de fora, porque cada ateliê decide se abre ou não.
CREATE TABLE feriado (
    Data       DATE        NOT NULL,
    Descricao  VARCHAR(60) NOT NULL,
    PRIMARY KEY (Data)
);

INSERT INTO feriado (Data, Descricao) VALUES
('2026-12-25', 'Natal'),
('2027-01-01', 'Confraternização Universal'),
('2027-03-26', 'Sexta-feira Santa'),
('2027-04-21', 'Tiradentes'),
('2027-05-01', 'Dia do Trabalho'),
('2027-09-07', 'Independência do Brasil'),
('2027-10-12', 'Nossa Senhora Aparecida'),
('2027-11-02', 'Finados'),
('2027-11-15', 'Proclamação da República'),
('2027-11-20', 'Dia da Consciência Negra'),
('2027-12-25', 'Natal');

DELIMITER $$

-- Recebe o prazo de entrega e os minutos de produção e devolve a data de início.
-- Vai voltando um dia por vez e só desconta os dias de segunda a sexta que não são feriado.
-- READS SQL DATA porque a função consulta a tabela feriado.
CREATE FUNCTION fn_data_inicio_producao(p_prazo DATE, p_minutos INT)
RETURNS DATE
READS SQL DATA
BEGIN
    DECLARE v_dias_trabalho INT;
    DECLARE v_data DATE;

    SET v_dias_trabalho = GREATEST(CEIL(p_minutos / 480), 1);
    SET v_data = p_prazo;

    WHILE v_dias_trabalho > 0 DO
        SET v_data = DATE_SUB(v_data, INTERVAL 1 DAY);
        -- DAYOFWEEK: 1 = domingo, 7 = sábado
        IF DAYOFWEEK(v_data) NOT IN (1, 7)
           AND NOT EXISTS (SELECT 1 FROM feriado WHERE Data = v_data) THEN
            SET v_dias_trabalho = v_dias_trabalho - 1;
        END IF;
    END WHILE;

    RETURN v_data;
END$$

DELIMITER ;


-- Plano de produção: a fila de produção com a data de início e um aviso para cada pedido.
-- SQL SECURITY DEFINER, como as outras views, para quem lê a view não precisar
-- de acesso à função nem às tabelas.
CREATE OR REPLACE SQL SECURITY DEFINER VIEW vw_plano_producao AS
SELECT
    p.IdPedido,
    c.NomeRazaoSocial                                           AS Cliente,
    p.Status,
    p.PrazoEntrega,
    p.TempoTotalProducao                                        AS MinutosDeProducao,
    GREATEST(CEIL(p.TempoTotalProducao / 480), 1)               AS DiasDeTrabalho,
    fn_data_inicio_producao(p.PrazoEntrega, p.TempoTotalProducao) AS InicioProducao,
    CASE
        WHEN p.Status = 'Em producao' THEN 'Em produção'
        WHEN fn_data_inicio_producao(p.PrazoEntrega, p.TempoTotalProducao) < CURDATE() THEN 'Atrasado: já devia ter começado'
        WHEN fn_data_inicio_producao(p.PrazoEntrega, p.TempoTotalProducao) = CURDATE() THEN 'Começar hoje'
        ELSE 'No prazo'
    END                                                         AS Situacao
FROM pedido p
JOIN cliente c ON c.IdCliente = p.IdCliente
WHERE p.Status IN ('Recebido', 'Em producao')
ORDER BY InicioProducao, p.IdPedido;

-- O artesão usa o plano para organizar o dia, e a assistente para responder o cliente.
-- A view não mostra dado pessoal além do nome, igual à vw_pedido_consulta.
GRANT SELECT ON cronosart_db.vw_plano_producao TO 'Operacional';
GRANT SELECT ON cronosart_db.vw_plano_producao TO 'Consulta';


-- -------------------------------------------------------------------
-- Conferência
-- -------------------------------------------------------------------

-- Os pedidos de teste do script 01.
SELECT * FROM vw_plano_producao;

-- Exemplos da função com datas fixas, para o resultado não depender do dia em que rodar.
-- Prazo numa segunda-feira (14/12/2026):
--   200 minutos = 1 dia de trabalho  -> começa na sexta, 11/12
--   1170 minutos = 3 dias de trabalho -> começa na quarta, 09/12
--   2000 minutos = 5 dias de trabalho -> começa na segunda anterior, 07/12
-- Prazo na segunda 28/12/2026, com o Natal na sexta 25/12:
--   200 minutos = 1 dia de trabalho  -> pula o fim de semana e o feriado e começa na quinta, 24/12
SELECT
    fn_data_inicio_producao('2026-12-14', 200)  AS prazo_seg_200min,
    fn_data_inicio_producao('2026-12-14', 1170) AS prazo_seg_1170min,
    fn_data_inicio_producao('2026-12-14', 2000) AS prazo_seg_2000min,
    fn_data_inicio_producao('2026-12-28', 200)  AS prazo_depois_do_natal;
