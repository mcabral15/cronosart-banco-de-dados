-- 04_transacoes.sql
-- Transações e stored procedures do CronosArt.
--
-- sp_inserir_pedido grava o pedido e todos os itens em uma única transação.
-- Ou tudo é confirmado com COMMIT, ou nada fica gravado. Sem a transação, um erro no
-- segundo item deixaria o pedido salvo só com o primeiro item e com o tempo total errado.
--
-- Cenários deste script:
--   1. pedido válido com 2 itens                -> COMMIT
--   2. quantidade negativa no 2º item           -> ROLLBACK (atomicidade)
--   3. produto inexistente                      -> ROLLBACK
--   4. prazo de entrega no passado              -> ROLLBACK
--   5. cliente inexistente                      -> ROLLBACK
--   6. SAVEPOINT e ROLLBACK TO SAVEPOINT        -> desfaz só o 2º item e depois COMMIT
--   7. alteração desfeita com ROLLBACK manual
--
-- Os cenários de falha rodam pela sp_demo_cenario_pedido, que captura o erro e mostra
-- as contagens antes e depois. Assim o script inteiro roda sem parar no primeiro erro.

USE cronosart_db;

DROP PROCEDURE IF EXISTS sp_inserir_pedido;
DROP PROCEDURE IF EXISTS sp_demo_cenario_pedido;

DELIMITER $$

-- p_Itens é uma lista JSON, por exemplo:
-- '[{"IdProduto":1,"Quantidade":10},{"IdProduto":4,"Quantidade":2}]'
CREATE PROCEDURE sp_inserir_pedido(
    IN  p_IdCliente          INT,
    IN  p_PrazoEntrega       DATE,
    IN  p_NaturezaOperacao   VARCHAR(100),
    IN  p_IndicadorPresenca  INT,
    IN  p_FormaPagamento     INT,
    IN  p_MeioPagamento      INT,
    IN  p_Itens              JSON,
    OUT p_IdPedido           INT
)
BEGIN
    DECLARE v_cliente    INT DEFAULT NULL;
    DECLARE v_total      DECIMAL(10,2) DEFAULT 0;
    DECLARE v_qtd_itens  INT DEFAULT 0;
    DECLARE v_i          INT DEFAULT 0;
    DECLARE v_produto    INT;
    DECLARE v_quantidade INT;

    -- Qualquer erro (validação, trigger ou chave estrangeira) cai aqui:
    -- desfaz tudo o que a transação fez e devolve o erro para quem chamou.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        SET p_IdPedido = NULL;
        ROLLBACK;
        RESIGNAL;
    END;

    SET p_IdPedido = NULL;

    START TRANSACTION;

    IF p_Itens IS NULL OR JSON_LENGTH(p_Itens) = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'O pedido precisa ter pelo menos um item.';
    END IF;

    -- FOR SHARE trava a linha do cliente para leitura: outra transação não consegue
    -- alterar ou apagar esse cliente até este pedido terminar.
    SELECT IdCliente INTO v_cliente
      FROM cliente
     WHERE IdCliente = p_IdCliente
       FOR SHARE;

    IF v_cliente IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cliente não encontrado.';
    END IF;

    -- Total do pedido = soma de quantidade * valor unitário de cada item.
    SELECT COALESCE(SUM(jt.Quantidade * pr.ValorUnitario), 0)
      INTO v_total
      FROM JSON_TABLE(p_Itens, '$[*]' COLUMNS (
               IdProduto  INT PATH '$.IdProduto',
               Quantidade INT PATH '$.Quantidade')) AS jt
      JOIN produto pr ON pr.IdProduto = jt.IdProduto;

    -- Cabeçalho do pedido. Dispara trg_validar_prazo_pedido e o log de pedido.
    INSERT INTO pedido (IdCliente, DataPedido, PrazoEntrega, Status, TotalPago,
                        NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento)
    VALUES (p_IdCliente, CURDATE(), p_PrazoEntrega, 'Recebido', v_total,
            p_NaturezaOperacao, p_IndicadorPresenca, p_FormaPagamento, p_MeioPagamento);

    SET p_IdPedido = LAST_INSERT_ID();

    -- Um INSERT por item. Cada um dispara trg_calcular_tempo_item (validação e cálculo),
    -- trg_atualizar_tempo_pedido (soma no pedido) e os logs.
    SET v_qtd_itens = JSON_LENGTH(p_Itens);
    WHILE v_i < v_qtd_itens DO
        SET v_produto    = JSON_EXTRACT(p_Itens, CONCAT('$[', v_i, '].IdProduto'));
        SET v_quantidade = JSON_EXTRACT(p_Itens, CONCAT('$[', v_i, '].Quantidade'));

        INSERT INTO item_pedido (IdPedido, IdProduto, QuantidadeVenda)
        VALUES (p_IdPedido, v_produto, v_quantidade);

        SET v_i = v_i + 1;
    END WHILE;

    COMMIT;
END$$


-- Procedure só para demonstrar os cenários de falha dentro de um script.
-- Ela chama sp_inserir_pedido, captura o erro e mostra as contagens de pedidos,
-- itens e linhas de log antes e depois. Se as contagens forem iguais, o ROLLBACK funcionou.
CREATE PROCEDURE sp_demo_cenario_pedido(
    IN p_cenario       VARCHAR(100),
    IN p_IdCliente     INT,
    IN p_PrazoEntrega  DATE,
    IN p_Itens         JSON
)
BEGIN
    DECLARE v_pedidos_antes INT;
    DECLARE v_itens_antes   INT;
    DECLARE v_log_antes     INT;
    DECLARE v_id            INT DEFAULT NULL;
    DECLARE v_msg           TEXT DEFAULT 'sem erro';

    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;

    SELECT COUNT(*) INTO v_pedidos_antes FROM pedido;
    SELECT COUNT(*) INTO v_itens_antes   FROM item_pedido;
    SELECT (SELECT COUNT(*) FROM log_pedido) + (SELECT COUNT(*) FROM log_item_pedido) INTO v_log_antes;

    CALL sp_inserir_pedido(p_IdCliente, p_PrazoEntrega, 'Venda de mercadoria', 1, 1, 1, p_Itens, v_id);

    SELECT p_cenario AS Cenario,
           v_msg     AS MensagemDeErro,
           v_id      AS PedidoCriado,
           v_pedidos_antes AS PedidosAntes,
           (SELECT COUNT(*) FROM pedido) AS PedidosDepois,
           v_itens_antes AS ItensAntes,
           (SELECT COUNT(*) FROM item_pedido) AS ItensDepois,
           v_log_antes AS LogAntes,
           (SELECT COUNT(*) FROM log_pedido) + (SELECT COUNT(*) FROM log_item_pedido) AS LogDepois;
END$$

DELIMITER ;

-- O artesão grava pedidos pela procedure. O GRANT fica aqui porque a procedure
-- precisa existir antes de receber privilégio.
GRANT EXECUTE ON PROCEDURE cronosart_db.sp_inserir_pedido TO 'Operacional';


-- -------------------------------------------------------------------
-- Cenário 1: sucesso (COMMIT)
-- 10 chaveiros de acrílico (lote de 5 em 40 min) = 80 min + 30% = 104 min
--  2 pins esmaltados (lote de 1 em 20 min)       = 40 min + 30% =  52 min
-- Tempo total esperado: 156 min. Total esperado: 10 x 8,90 + 2 x 16,20 = 121,40
-- -------------------------------------------------------------------
SET @id_pedido = NULL;
CALL sp_inserir_pedido(1, DATE_ADD(CURDATE(), INTERVAL 15 DAY), 'Venda de mercadoria', 1, 1, 1,
     '[{"IdProduto":1,"Quantidade":10},{"IdProduto":4,"Quantidade":2}]', @id_pedido);

SELECT IdPedido, Status, TotalPago, TempoTotalProducao FROM pedido WHERE IdPedido = @id_pedido;
SELECT IdItemPedido, IdProduto, QuantidadeVenda, TempoCalculado FROM item_pedido WHERE IdPedido = @id_pedido;


-- -------------------------------------------------------------------
-- Cenários 2 a 5: falha e ROLLBACK
-- Em todos, PedidosAntes = PedidosDepois, ItensAntes = ItensDepois e LogAntes = LogDepois.
-- -------------------------------------------------------------------

-- 2. O 1º item é válido e chega a ser inserido. O 2º tem quantidade negativa e a trigger
--    recusa. O ROLLBACK desfaz também o pedido e o 1º item (atomicidade).
CALL sp_demo_cenario_pedido('2. Quantidade negativa no 2º item', 1, DATE_ADD(CURDATE(), INTERVAL 15 DAY),
     '[{"IdProduto":2,"Quantidade":5},{"IdProduto":3,"Quantidade":-1}]');

-- 3. Produto que não existe: a trigger do item recusa.
CALL sp_demo_cenario_pedido('3. Produto inexistente', 2, DATE_ADD(CURDATE(), INTERVAL 10 DAY),
     '[{"IdProduto":99,"Quantidade":3}]');

-- 4. Prazo de entrega no passado: a trigger de validação do pedido recusa.
CALL sp_demo_cenario_pedido('4. Prazo de entrega no passado', 3, DATE_SUB(CURDATE(), INTERVAL 1 DAY),
     '[{"IdProduto":2,"Quantidade":2}]');

-- 5. Cliente que não existe: a própria procedure recusa antes de gravar.
CALL sp_demo_cenario_pedido('5. Cliente inexistente', 999, DATE_ADD(CURDATE(), INTERVAL 10 DAY),
     '[{"IdProduto":2,"Quantidade":2}]');


-- -------------------------------------------------------------------
-- Cenário 6: SAVEPOINT e ROLLBACK TO SAVEPOINT
-- O pedido e o 1º item ficam, o 2º item é desfeito, e o resto é confirmado.
-- O tempo do pedido volta junto, porque a trigger de atualização roda dentro da
-- mesma transação.
-- 4 bottons 38 mm = 16 min + 30% = 21 min | 6 bottons 58 mm = 24 min + 30% = 32 min
-- -------------------------------------------------------------------
START TRANSACTION;

INSERT INTO pedido (IdCliente, DataPedido, PrazoEntrega, Status, TotalPago,
                    NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento)
VALUES (3, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 7 DAY), 'Recebido', 26.00,
        'Venda de mercadoria', 1, 1, 1);
SET @id_sv = LAST_INSERT_ID();

INSERT INTO item_pedido (IdPedido, IdProduto, QuantidadeVenda) VALUES (@id_sv, 2, 4);

SAVEPOINT sv_apos_item_1;

INSERT INTO item_pedido (IdPedido, IdProduto, QuantidadeVenda) VALUES (@id_sv, 3, 6);

SELECT 'antes do ROLLBACK TO SAVEPOINT' AS Momento,
       (SELECT COUNT(*) FROM item_pedido WHERE IdPedido = @id_sv) AS Itens,
       (SELECT TempoTotalProducao FROM pedido WHERE IdPedido = @id_sv) AS TempoTotal;

ROLLBACK TO SAVEPOINT sv_apos_item_1;

SELECT 'depois do ROLLBACK TO SAVEPOINT' AS Momento,
       (SELECT COUNT(*) FROM item_pedido WHERE IdPedido = @id_sv) AS Itens,
       (SELECT TempoTotalProducao FROM pedido WHERE IdPedido = @id_sv) AS TempoTotal;

COMMIT;

SELECT 'depois do COMMIT' AS Momento,
       (SELECT COUNT(*) FROM item_pedido WHERE IdPedido = @id_sv) AS Itens,
       (SELECT TempoTotalProducao FROM pedido WHERE IdPedido = @id_sv) AS TempoTotal;


-- -------------------------------------------------------------------
-- Cenário 7: ROLLBACK manual
-- Alguém cancela o pedido 1 por engano. Como a transação ainda não foi confirmada,
-- o ROLLBACK devolve o status original.
-- -------------------------------------------------------------------
START TRANSACTION;

UPDATE pedido SET Status = 'Cancelado' WHERE IdPedido = 1;
SELECT 'dentro da transação' AS Momento, Status FROM pedido WHERE IdPedido = 1;

ROLLBACK;

SELECT 'depois do ROLLBACK' AS Momento, Status FROM pedido WHERE IdPedido = 1;
