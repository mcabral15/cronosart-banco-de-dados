-- 05_testes.sql
-- Roteiro de testes do CronosArt: segurança, triggers e transações funcionando juntos.
--
-- Rode os scripts 01 a 04 antes. Este roteiro é dividido em partes, e cada parte
-- é executada em uma conexão diferente, com o usuário indicado. Exemplo no terminal:
--
--   mysql -u artesao_producao -p cronosart_db      (senha: Artesao#2026)
--   mysql -u assistente_vendas -p cronosart_db     (senha: Vendas#2026)
--   mysql -u gestora_cronos -p cronosart_db        (senha: Gestora#2026)
--   mysql -u backup_cronos -p cronosart_db         (senha: Backup#2026)
--
-- Os comandos marcados com "ERRO ESPERADO" devem mesmo falhar: são as negações de acesso
-- e as regras de negócio funcionando.


-- ===================================================================
-- PARTE 1 | conectar como artesao_producao (perfil Operacional)
-- ===================================================================
USE cronosart_db;

-- Passo 1: o usuário operacional está conectado, com a role ativa.
SELECT CURRENT_USER(), CURRENT_ROLE();

-- Passo 2 e 3: o artesão registra um pedido pela procedure transacional.
-- As triggers validam o prazo, calculam o tempo de cada item, somam o tempo no pedido
-- e gravam tudo no log com o usuário artesao_producao.
-- 4 chaveiros 3D (lote de 2 em 45 min) = 90 min + 30% = 117 min
-- 20 bottons 38 mm (lote de 1 em 4 min) = 80 min + 30% = 104 min  -> total 221 min
SET @id_pedido = NULL;
CALL sp_inserir_pedido(4, DATE_ADD(CURDATE(), INTERVAL 10 DAY), 'Venda de mercadoria', 1, 1, 1,
     '[{"IdProduto":5,"Quantidade":4},{"IdProduto":2,"Quantidade":20}]', @id_pedido);

SELECT IdPedido, Status, TotalPago, TempoTotalProducao FROM pedido WHERE IdPedido = @id_pedido;
SELECT IdItemPedido, IdProduto, QuantidadeVenda, TempoCalculado FROM item_pedido WHERE IdPedido = @id_pedido;

-- O artesão começa a produção. UPDATE é permitido para o perfil e gera log U_OLD e U_NEW.
UPDATE pedido SET Status = 'Em producao' WHERE IdPedido = @id_pedido;

-- Passo 4 (falha): pedido com quantidade zero no 2º item. A trigger recusa,
-- a procedure faz ROLLBACK e nada fica gravado.
SELECT (SELECT COUNT(*) FROM pedido) AS PedidosAntes, (SELECT COUNT(*) FROM item_pedido) AS ItensAntes;

SET @id_erro = NULL;
-- ERRO ESPERADO: ERROR 1644 (45000): A quantidade do item deve ser maior que zero.
CALL sp_inserir_pedido(4, DATE_ADD(CURDATE(), INTERVAL 10 DAY), 'Venda de mercadoria', 1, 1, 1,
     '[{"IdProduto":1,"Quantidade":5},{"IdProduto":6,"Quantidade":0}]', @id_erro);

SELECT @id_erro AS PedidoCriado;
SELECT (SELECT COUNT(*) FROM pedido) AS PedidosDepois, (SELECT COUNT(*) FROM item_pedido) AS ItensDepois;

-- Negação de acesso: o perfil operacional não tem DELETE.
-- ERRO ESPERADO: ERROR 1142 (42000): DELETE command denied to user 'artesao_producao'@'localhost' for table 'pedido'
DELETE FROM pedido WHERE IdPedido = 1;

-- Negação de acesso: o perfil operacional não lê o log das próprias ações.
-- ERRO ESPERADO: ERROR 1142 (42000): SELECT command denied ... for table 'log_pedido'
SELECT * FROM log_pedido;


-- ===================================================================
-- PARTE 2 | conectar como assistente_vendas (perfil Consulta)
-- ===================================================================
USE cronosart_db;

SELECT CURRENT_USER(), CURRENT_ROLE();

-- Pelas views a assistente vê os pedidos e os clientes, sem dados pessoais.
SELECT * FROM vw_cliente_consulta;
SELECT * FROM vw_pedido_consulta ORDER BY PrazoEntrega;

-- O plano de produção (script 06) ajuda a responder quando o pedido começa a ser feito.
SELECT IdPedido, Cliente, PrazoEntrega, InicioProducao, Situacao FROM vw_plano_producao;

-- Negação de acesso: a tabela cliente (com CPF/CNPJ e e-mail) não é liberada.
-- ERRO ESPERADO: ERROR 1142 (42000): SELECT command denied to user 'assistente_vendas'@'localhost' for table 'cliente'
SELECT CpfCnpj FROM cliente;

-- Negação de acesso: o perfil de consulta não grava nada.
-- ERRO ESPERADO: ERROR 1142 (42000): INSERT command denied ... for table 'pedido'
INSERT INTO pedido (IdCliente, DataPedido, PrazoEntrega, NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento)
VALUES (1, CURDATE(), CURDATE(), 'Venda de mercadoria', 1, 1, 1);


-- ===================================================================
-- PARTE 3 | conectar como gestora_cronos (perfil Administrador)
-- ===================================================================
USE cronosart_db;

SELECT CURRENT_USER(), CURRENT_ROLE();

-- Passo 5: o log mostra quem fez o quê e quando.
-- As ações do artesão aparecem com o usuário dele. O pedido que falhou na Parte 1
-- não aparece, porque o ROLLBACK desfez também as linhas de log.
SELECT id, responsavel, dhevento, tipoEvento, IdPedido, Status, TotalPago, TempoTotalProducao
FROM log_pedido
WHERE responsavel LIKE 'artesao_producao%'
ORDER BY id;

SELECT id, responsavel, dhevento, tipoEvento, IdItemPedido, IdPedido, IdProduto, QuantidadeVenda, TempoCalculado
FROM log_item_pedido
WHERE responsavel LIKE 'artesao_producao%'
ORDER BY id;

-- Resumo de todas as tabelas de log: quantos eventos de cada tipo cada usuário gerou.
SELECT responsavel, tabela, tipoEvento, COUNT(*) AS eventos
FROM (
    SELECT responsavel, 'pedido'      AS tabela, tipoEvento FROM log_pedido
    UNION ALL
    SELECT responsavel, 'item_pedido' AS tabela, tipoEvento FROM log_item_pedido
    UNION ALL
    SELECT responsavel, 'cliente'     AS tabela, tipoEvento FROM log_cliente
) AS eventos_log
GROUP BY responsavel, tabela, tipoEvento
ORDER BY responsavel, tabela, tipoEvento;

-- A fila de produção, que é o objetivo do sistema: pedidos abertos pelo prazo.
SELECT * FROM vw_fila_producao;

-- E o plano de produção, com a data em que cada pedido precisa começar.
SELECT * FROM vw_plano_producao;


-- ===================================================================
-- PARTE 4 | conectar como backup_cronos (perfil Backup)
-- ===================================================================
USE cronosart_db;

SELECT CURRENT_USER(), CURRENT_ROLE();

-- O usuário de backup lê tudo, inclusive o log, porque a cópia precisa estar completa.
SELECT COUNT(*) AS pedidos FROM pedido;
SELECT COUNT(*) AS eventos_no_log FROM log_pedido;

-- Negação de acesso: o backup não altera dados.
-- ERRO ESPERADO: ERROR 1142 (42000): UPDATE command denied to user 'backup_cronos'@'localhost' for table 'pedido'
UPDATE pedido SET Status = 'Cancelado' WHERE IdPedido = 1;

-- Negação de acesso: o backup não apaga tabelas.
-- ERRO ESPERADO: ERROR 1142 (42000): DROP command denied to user 'backup_cronos'@'localhost' for table 'log_pedido'
DROP TABLE log_pedido;

-- O backup em si é feito fora do mysql, no terminal:
--   mysqldump -u backup_cronos -p --single-transaction --no-tablespaces --routines --triggers cronosart_db > backup_cronosart.sql
