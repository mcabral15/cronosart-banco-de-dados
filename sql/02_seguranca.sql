-- 02_seguranca.sql
-- Roles, usuários, views e privilégios do CronosArt.
--
-- Os perfis seguem o que um ateliê em crescimento teria:
--   Administrador -> gestora_cronos     (dona do ateliê, controle total)
--   Operacional   -> artesao_producao   (registra pedidos e atualiza a produção)
--   Consulta      -> assistente_vendas  (só consulta, sem ver dados pessoais)
--
-- Princípio do menor privilégio: cada perfil recebe só o que precisa para trabalhar.
-- As senhas abaixo são de um banco de testes local, não são senhas reais.

USE cronosart_db;

-- Permite rodar o script mais de uma vez.
DROP USER IF EXISTS 'gestora_cronos'@'localhost', 'artesao_producao'@'localhost', 'assistente_vendas'@'localhost';
DROP ROLE IF EXISTS 'Administrador', 'Operacional', 'Consulta';


-- -------------------------------------------------------------------
-- Views para o perfil de consulta
-- -------------------------------------------------------------------
-- Quem só atende o cliente não precisa de CPF/CNPJ, e-mail, endereço, telefone,
-- valor pago nem código NCM. As views mostram só o necessário.
-- SQL SECURITY DEFINER faz a view rodar com os privilégios de quem a criou, então
-- o usuário consegue ler a view sem ter acesso nenhum às tabelas base.

CREATE OR REPLACE SQL SECURITY DEFINER VIEW vw_cliente_consulta AS
SELECT IdCliente, NomeRazaoSocial, TipoPessoa
FROM cliente;

CREATE OR REPLACE SQL SECURITY DEFINER VIEW vw_produto_consulta AS
SELECT IdProduto, SKU, Descricao, ValorUnitario, UnidadeComercial
FROM produto;

CREATE OR REPLACE SQL SECURITY DEFINER VIEW vw_pedido_consulta AS
SELECT p.IdPedido, c.NomeRazaoSocial AS Cliente, p.DataPedido, p.PrazoEntrega,
       p.Status, p.TempoTotalProducao
FROM pedido p
JOIN cliente c ON c.IdCliente = p.IdCliente;

CREATE OR REPLACE SQL SECURITY DEFINER VIEW vw_item_pedido_consulta AS
SELECT i.IdItemPedido, i.IdPedido, pr.Descricao AS Produto, i.QuantidadeVenda, i.TempoCalculado
FROM item_pedido i
JOIN produto pr ON pr.IdProduto = i.IdProduto;


-- -------------------------------------------------------------------
-- Roles
-- -------------------------------------------------------------------
CREATE ROLE 'Administrador', 'Operacional', 'Consulta';

-- Administrador: todos os privilégios no schema. A gestora corrige e exclui registros
-- e é a única que lê as tabelas de log (criadas no script 03, já cobertas por cronosart_db.*).
GRANT ALL PRIVILEGES ON cronosart_db.* TO 'Administrador';

-- Operacional: SELECT, INSERT e UPDATE só nas tabelas que o artesão usa.
-- Sem DELETE (um DELETE errado apagaria histórico de pedidos) e sem DDL.
-- Também não recebe acesso ao log, para não ver nem mexer no rastro das próprias ações.
-- O EXECUTE da procedure sp_inserir_pedido é dado no script 04, depois que ela existe.
GRANT SELECT, INSERT, UPDATE ON cronosart_db.enderecos   TO 'Operacional';
GRANT SELECT, INSERT, UPDATE ON cronosart_db.cliente     TO 'Operacional';
GRANT SELECT, INSERT, UPDATE ON cronosart_db.telefone    TO 'Operacional';
GRANT SELECT, INSERT, UPDATE ON cronosart_db.produto     TO 'Operacional';
GRANT SELECT, INSERT, UPDATE ON cronosart_db.pedido      TO 'Operacional';
GRANT SELECT, INSERT, UPDATE ON cronosart_db.item_pedido TO 'Operacional';
GRANT SELECT ON cronosart_db.vw_fila_producao TO 'Operacional';

-- Consulta: só SELECT, e só nas views. Não tem acesso a nenhuma tabela.
GRANT SELECT ON cronosart_db.vw_cliente_consulta     TO 'Consulta';
GRANT SELECT ON cronosart_db.vw_produto_consulta     TO 'Consulta';
GRANT SELECT ON cronosart_db.vw_pedido_consulta      TO 'Consulta';
GRANT SELECT ON cronosart_db.vw_item_pedido_consulta TO 'Consulta';


-- -------------------------------------------------------------------
-- Usuários (um por role)
-- -------------------------------------------------------------------
CREATE USER 'gestora_cronos'@'localhost'    IDENTIFIED BY 'Gestora#2026';
CREATE USER 'artesao_producao'@'localhost'  IDENTIFIED BY 'Artesao#2026';
CREATE USER 'assistente_vendas'@'localhost' IDENTIFIED BY 'Vendas#2026';

GRANT 'Administrador' TO 'gestora_cronos'@'localhost';
GRANT 'Operacional'   TO 'artesao_producao'@'localhost';
GRANT 'Consulta'      TO 'assistente_vendas'@'localhost';

-- Sem isso a role fica concedida mas inativa quando o usuário faz login.
SET DEFAULT ROLE ALL TO
    'gestora_cronos'@'localhost',
    'artesao_producao'@'localhost',
    'assistente_vendas'@'localhost';


-- -------------------------------------------------------------------
-- Conferência dos privilégios
-- -------------------------------------------------------------------
SHOW GRANTS FOR 'Operacional';
SHOW GRANTS FOR 'artesao_producao'@'localhost' USING 'Operacional';
SHOW GRANTS FOR 'assistente_vendas'@'localhost' USING 'Consulta';

-- Demonstração de REVOKE: o DELETE em item_pedido é dado ao Operacional e retirado
-- em seguida. Os dois SHOW GRANTS mostram a diferença.
GRANT DELETE ON cronosart_db.item_pedido TO 'Operacional';
SHOW GRANTS FOR 'Operacional';

REVOKE DELETE ON cronosart_db.item_pedido FROM 'Operacional';
SHOW GRANTS FOR 'Operacional';

-- A negação de acesso (ERROR 1142) precisa de uma conexão com o próprio usuário,
-- por isso está no roteiro 05_testes.sql.
