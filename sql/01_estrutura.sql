-- 01_estrutura.sql
-- CronosArt: estrutura do banco e carga de dados de teste.
--
-- O CronosArt é um sistema de gestão de produção para ateliês de artesanato geek
-- (chaveiros, pins e bottons feitos sob encomenda). No projeto de extensão o banco
-- era SQLite com uma usuária só. Para a AF2 ele foi portado para MySQL 8.
--
-- Tabelas: enderecos, cliente, telefone, produto, pedido e item_pedido.
-- O relacionamento N:N entre pedido e produto é resolvido pela tabela item_pedido.
-- Todos os clientes, endereços e telefones são fictícios.

DROP DATABASE IF EXISTS cronosart_db;
CREATE DATABASE cronosart_db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE cronosart_db;

CREATE TABLE enderecos (
    IdEndereco   INT          NOT NULL AUTO_INCREMENT,
    CEP          VARCHAR(10)  NOT NULL,
    UF           CHAR(2)      NOT NULL,
    Cidade       VARCHAR(50)  NOT NULL,
    Bairro       VARCHAR(50)  NOT NULL,
    Logradouro   VARCHAR(100) NOT NULL,
    Numero       VARCHAR(10)  NOT NULL,
    Complemento  VARCHAR(100) NULL,
    PRIMARY KEY (IdEndereco)
);

-- Um cliente pode ter um endereço residencial e outro de entrega.
CREATE TABLE cliente (
    IdCliente              INT          NOT NULL AUTO_INCREMENT,
    NomeRazaoSocial        VARCHAR(150) NOT NULL,
    TipoPessoa             CHAR(1)      NOT NULL,
    CpfCnpj                VARCHAR(18)  NOT NULL,
    Email                  VARCHAR(100) NULL,
    IdEnderecoResidencial  INT          NULL,
    IdEnderecoEntrega      INT          NULL,
    PRIMARY KEY (IdCliente),
    UNIQUE KEY uk_cliente_cpfcnpj (CpfCnpj),
    CONSTRAINT fk_cliente_end_residencial FOREIGN KEY (IdEnderecoResidencial) REFERENCES enderecos (IdEndereco),
    CONSTRAINT fk_cliente_end_entrega     FOREIGN KEY (IdEnderecoEntrega)     REFERENCES enderecos (IdEndereco),
    CHECK (TipoPessoa IN ('F', 'J'))
);

CREATE TABLE telefone (
    IdTelefone  INT          NOT NULL AUTO_INCREMENT,
    IdCliente   INT          NOT NULL,
    Regiao      VARCHAR(5)   NOT NULL,
    DDD         CHAR(2)      NOT NULL,
    Numero      VARCHAR(9)   NOT NULL,
    Observacao  VARCHAR(255) NULL,
    PRIMARY KEY (IdTelefone),
    CONSTRAINT fk_telefone_cliente FOREIGN KEY (IdCliente) REFERENCES cliente (IdCliente)
);

-- QuantidadeProducao é o tamanho do lote e DuracaoProducao é quanto tempo (em minutos)
-- leva para produzir um lote. Com os dois dá para calcular o tempo de qualquer pedido.
-- O CHECK foi incluído na AF2: lote e duração precisam ser maiores que zero.
CREATE TABLE produto (
    IdProduto           INT          NOT NULL AUTO_INCREMENT,
    SKU                 VARCHAR(50)  NOT NULL,
    Descricao           VARCHAR(255) NOT NULL,
    QuantidadeProducao  INT          NOT NULL,
    DuracaoProducao     INT          NOT NULL,
    ValorUnitario       DECIMAL(5,2) NOT NULL,
    UnidadeComercial    VARCHAR(10)  NOT NULL,
    CodigoNCM           VARCHAR(8)   NOT NULL,
    PRIMARY KEY (IdProduto),
    UNIQUE KEY uk_produto_sku (SKU),
    CONSTRAINT ck_produto_lote_duracao CHECK (QuantidadeProducao > 0 AND DuracaoProducao > 0)
);

-- TempoTotalProducao (em minutos) foi criado na AF2. Ele não é digitado por ninguém:
-- a trigger trg_atualizar_tempo_pedido soma o tempo de cada item inserido.
CREATE TABLE pedido (
    IdPedido            INT           NOT NULL AUTO_INCREMENT,
    IdCliente           INT           NOT NULL,
    DataPedido          DATE          NOT NULL,
    PrazoEntrega        DATE          NOT NULL,
    Status              VARCHAR(50)   NOT NULL DEFAULT 'Recebido',
    TotalPago           DECIMAL(10,2) NOT NULL DEFAULT 0,
    NaturezaOperacao    VARCHAR(100)  NOT NULL,
    IndicadorPresenca   INT           NOT NULL,
    FormaPagamento      INT           NOT NULL,
    MeioPagamento       INT           NOT NULL,
    TempoTotalProducao  INT           NOT NULL DEFAULT 0,
    PRIMARY KEY (IdPedido),
    CONSTRAINT fk_pedido_cliente FOREIGN KEY (IdCliente) REFERENCES cliente (IdCliente),
    CHECK (Status IN ('Recebido', 'Em producao', 'Concluido', 'Entregue', 'Cancelado'))
);

-- Tabela associativa do N:N entre pedido e produto.
-- TempoCalculado é preenchido pela trigger trg_calcular_tempo_item.
CREATE TABLE item_pedido (
    IdItemPedido     INT NOT NULL AUTO_INCREMENT,
    IdPedido         INT NOT NULL,
    IdProduto        INT NOT NULL,
    QuantidadeVenda  INT NOT NULL,
    TempoCalculado   INT NULL,
    PRIMARY KEY (IdItemPedido),
    CONSTRAINT fk_item_pedido  FOREIGN KEY (IdPedido)  REFERENCES pedido (IdPedido),
    CONSTRAINT fk_item_produto FOREIGN KEY (IdProduto) REFERENCES produto (IdProduto)
);

-- Fila de produção: a função principal do CronosArt. Mostra os pedidos que ainda não
-- foram concluídos, do prazo mais próximo para o mais distante.
CREATE VIEW vw_fila_producao AS
SELECT
    p.IdPedido,
    c.NomeRazaoSocial AS Cliente,
    p.PrazoEntrega,
    p.Status,
    p.TempoTotalProducao AS MinutosDeProducao,
    DATEDIFF(p.PrazoEntrega, CURDATE()) AS DiasAtePrazo
FROM pedido p
JOIN cliente c ON c.IdCliente = p.IdCliente
WHERE p.Status IN ('Recebido', 'Em producao')
ORDER BY p.PrazoEntrega, p.IdPedido;


-- -------------------------------------------------------------------
-- Dados de teste (todos fictícios)
-- -------------------------------------------------------------------

INSERT INTO enderecos (CEP, UF, Cidade, Bairro, Logradouro, Numero, Complemento) VALUES
('09500-100', 'SP', 'São Caetano do Sul', 'Centro',        'Rua das Acácias',       '120', NULL),
('09500-200', 'SP', 'São Caetano do Sul', 'Santa Paula',   'Rua dos Ipês',          '45',  'Apto 32'),
('09700-300', 'SP', 'São Bernardo do Campo', 'Centro',     'Avenida das Palmeiras', '800', 'Sala 4'),
('09000-400', 'SP', 'Santo André',        'Jardim',        'Rua dos Girassóis',     '17',  NULL),
('09900-500', 'SP', 'Diadema',            'Centro',        'Rua das Orquídeas',     '230', NULL),
('09500-600', 'SP', 'São Caetano do Sul', 'Barcelona',     'Rua das Margaridas',    '99',  'Casa 2');

INSERT INTO cliente (NomeRazaoSocial, TipoPessoa, CpfCnpj, Email, IdEnderecoResidencial, IdEnderecoEntrega) VALUES
('Ana Silva',                'F', '000.000.000-01',     'ana.silva@exemplo.com',        1, 1),
('Boutique de Artes LTDA',   'J', '00.000.000/0001-02', 'contato@boutiqueartes.exemplo', 3, 3),
('Carlos Souza',             'F', '000.000.000-03',     'carlos.souza@exemplo.com',     2, 6),
('Loja Nerd Point ME',       'J', '00.000.000/0001-04', 'compras@nerdpoint.exemplo',    4, 4),
('Beatriz Lima',             'F', '000.000.000-05',     NULL,                           5, 5);

INSERT INTO telefone (IdCliente, Regiao, DDD, Numero, Observacao) VALUES
(1, '+55', '11', '900000001', 'Celular'),
(2, '+55', '11', '30000002',  'Comercial'),
(2, '+55', '11', '900000002', 'WhatsApp da loja'),
(3, '+55', '11', '900000003', NULL),
(4, '+55', '11', '900000004', 'Falar com o setor de compras'),
(5, '+55', '11', '900000005', NULL);

INSERT INTO produto (SKU, Descricao, QuantidadeProducao, DuracaoProducao, ValorUnitario, UnidadeComercial, CodigoNCM) VALUES
('CHV-ACR-01', 'Chaveiro de acrílico personalizado',  5, 40,  8.90, 'UN', '39264000'),
('BTN-38-01',  'Botton 38 mm personalizado',          1,  4,  6.50, 'UN', '83089010'),
('BTN-58-01',  'Botton 58 mm personalizado',          1,  4,  7.90, 'UN', '83089010'),
('PIN-ESM-01', 'Pin esmaltado personalizado',         1, 20, 16.20, 'UN', '71171900'),
('CHV-3D-01',  'Chaveiro impresso em 3D',             2, 45, 14.90, 'UN', '39264000'),
('IMA-GEL-01', 'Ímã de geladeira geek',               4, 30,  9.90, 'UN', '85051100');

-- Pedidos iniciais. As datas usam CURDATE() para o banco funcionar em qualquer dia.
INSERT INTO pedido (IdCliente, DataPedido, PrazoEntrega, Status, TotalPago, NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento) VALUES
(1, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 15 DAY), 'Recebido',    121.40, 'Venda de mercadoria', 1, 1, 1),
(2, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 20 DAY), 'Em producao', 228.20, 'Venda de mercadoria', 9, 2, 3),
(3, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 7 DAY),  'Recebido',     26.00, 'Venda de mercadoria', 1, 1, 1);

INSERT INTO item_pedido (IdPedido, IdProduto, QuantidadeVenda) VALUES
(1, 1, 10),
(1, 4, 2),
(2, 5, 10),
(2, 6, 8),
(3, 2, 4);

-- As triggers só são criadas no script 03, então o tempo dos itens carregados aqui
-- é calculado com a mesma fórmula que a trigger usa:
-- (quantidade / lote) * duração do lote, com 30% de margem de segurança.
UPDATE item_pedido i
JOIN produto pr ON pr.IdProduto = i.IdProduto
SET i.TempoCalculado = CEIL(i.QuantidadeVenda * pr.DuracaoProducao / pr.QuantidadeProducao * 1.3);

UPDATE pedido p
SET p.TempoTotalProducao = (SELECT COALESCE(SUM(i.TempoCalculado), 0)
                              FROM item_pedido i
                             WHERE i.IdPedido = p.IdPedido);
