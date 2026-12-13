-- 03_triggers.sql
-- Triggers de regra de negócio e auditoria do CronosArt.
--
-- Três triggers de regra de negócio, cada uma com uma finalidade:
--   trg_validar_prazo_pedido   BEFORE INSERT em pedido       validação (SIGNAL '45000')
--   trg_calcular_tempo_item    BEFORE INSERT em item_pedido  validação e cálculo do tempo do item
--   trg_atualizar_tempo_pedido AFTER INSERT em item_pedido   atualização derivada do tempo do pedido
--
-- E a auditoria: uma tabela log_<tabela> para cada uma das 6 tabelas, com 3 triggers
-- cada (AFTER INSERT, AFTER UPDATE e AFTER DELETE). O log guarda quem fez (USER()),
-- quando (NOW()), o tipo do evento e os valores da linha.
-- No UPDATE são gravadas duas linhas: U_OLD com os valores antes e U_NEW com os valores depois.
--
-- Como as regras estão no banco, elas valem para qualquer usuário ou programa que gravar dados.

USE cronosart_db;


-- -------------------------------------------------------------------
-- Regras de negócio
-- -------------------------------------------------------------------
DELIMITER $$

-- Não aceita pedido com prazo de entrega no passado nem antes da data do pedido.
-- O tempo total sempre começa em zero, quem soma são os itens.
CREATE TRIGGER trg_validar_prazo_pedido
BEFORE INSERT ON pedido
FOR EACH ROW
BEGIN
    IF NEW.PrazoEntrega < CURDATE() THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'O prazo de entrega não pode ser anterior à data de hoje.';
    END IF;

    IF NEW.PrazoEntrega < NEW.DataPedido THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'O prazo de entrega não pode ser anterior à data do pedido.';
    END IF;

    SET NEW.TempoTotalProducao = 0;
END$$

-- Recusa quantidade zero ou negativa e produto que não existe.
-- Calcula o tempo do item em minutos: (quantidade / lote) * duração do lote,
-- com 30% de margem de segurança, arredondando para cima.
CREATE TRIGGER trg_calcular_tempo_item
BEFORE INSERT ON item_pedido
FOR EACH ROW
BEGIN
    DECLARE v_lote INT DEFAULT NULL;
    DECLARE v_duracao INT DEFAULT NULL;

    IF NEW.QuantidadeVenda IS NULL OR NEW.QuantidadeVenda <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'A quantidade do item deve ser maior que zero.';
    END IF;

    SELECT QuantidadeProducao, DuracaoProducao
      INTO v_lote, v_duracao
      FROM produto
     WHERE IdProduto = NEW.IdProduto;

    IF v_lote IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Produto não encontrado. Confira o código do produto.';
    END IF;

    SET NEW.TempoCalculado = CEIL(NEW.QuantidadeVenda * v_duracao / v_lote * 1.3);
END$$

-- Atualização derivada: cada item inserido soma o seu tempo no total do pedido.
-- Assim o TempoTotalProducao nunca precisa ser digitado e não fica desatualizado.
CREATE TRIGGER trg_atualizar_tempo_pedido
AFTER INSERT ON item_pedido
FOR EACH ROW
BEGIN
    UPDATE pedido
       SET TempoTotalProducao = TempoTotalProducao + NEW.TempoCalculado
     WHERE IdPedido = NEW.IdPedido;
END$$

DELIMITER ;


-- -------------------------------------------------------------------
-- Tabelas de log
-- -------------------------------------------------------------------
CREATE TABLE log_enderecos (
    id           INT          NOT NULL AUTO_INCREMENT,
    responsavel  VARCHAR(100) NOT NULL,
    dhevento     DATETIME     NOT NULL,
    tipoEvento   VARCHAR(6)   NOT NULL,
    IdEndereco INT NULL,
    CEP VARCHAR(10) NULL,
    UF CHAR(2) NULL,
    Cidade VARCHAR(50) NULL,
    Bairro VARCHAR(50) NULL,
    Logradouro VARCHAR(100) NULL,
    Numero VARCHAR(10) NULL,
    Complemento VARCHAR(100) NULL,
    PRIMARY KEY (id)
);

CREATE TABLE log_cliente (
    id           INT          NOT NULL AUTO_INCREMENT,
    responsavel  VARCHAR(100) NOT NULL,
    dhevento     DATETIME     NOT NULL,
    tipoEvento   VARCHAR(6)   NOT NULL,
    IdCliente INT NULL,
    NomeRazaoSocial VARCHAR(150) NULL,
    TipoPessoa CHAR(1) NULL,
    CpfCnpj VARCHAR(18) NULL,
    Email VARCHAR(100) NULL,
    IdEnderecoResidencial INT NULL,
    IdEnderecoEntrega INT NULL,
    PRIMARY KEY (id)
);

CREATE TABLE log_telefone (
    id           INT          NOT NULL AUTO_INCREMENT,
    responsavel  VARCHAR(100) NOT NULL,
    dhevento     DATETIME     NOT NULL,
    tipoEvento   VARCHAR(6)   NOT NULL,
    IdTelefone INT NULL,
    IdCliente INT NULL,
    Regiao VARCHAR(5) NULL,
    DDD CHAR(2) NULL,
    Numero VARCHAR(9) NULL,
    Observacao VARCHAR(255) NULL,
    PRIMARY KEY (id)
);

CREATE TABLE log_produto (
    id           INT          NOT NULL AUTO_INCREMENT,
    responsavel  VARCHAR(100) NOT NULL,
    dhevento     DATETIME     NOT NULL,
    tipoEvento   VARCHAR(6)   NOT NULL,
    IdProduto INT NULL,
    SKU VARCHAR(50) NULL,
    Descricao VARCHAR(255) NULL,
    QuantidadeProducao INT NULL,
    DuracaoProducao INT NULL,
    ValorUnitario DECIMAL(5,2) NULL,
    UnidadeComercial VARCHAR(10) NULL,
    CodigoNCM VARCHAR(8) NULL,
    PRIMARY KEY (id)
);

CREATE TABLE log_pedido (
    id           INT          NOT NULL AUTO_INCREMENT,
    responsavel  VARCHAR(100) NOT NULL,
    dhevento     DATETIME     NOT NULL,
    tipoEvento   VARCHAR(6)   NOT NULL,
    IdPedido INT NULL,
    IdCliente INT NULL,
    DataPedido DATE NULL,
    PrazoEntrega DATE NULL,
    Status VARCHAR(50) NULL,
    TotalPago DECIMAL(10,2) NULL,
    NaturezaOperacao VARCHAR(100) NULL,
    IndicadorPresenca INT NULL,
    FormaPagamento INT NULL,
    MeioPagamento INT NULL,
    TempoTotalProducao INT NULL,
    PRIMARY KEY (id)
);

CREATE TABLE log_item_pedido (
    id           INT          NOT NULL AUTO_INCREMENT,
    responsavel  VARCHAR(100) NOT NULL,
    dhevento     DATETIME     NOT NULL,
    tipoEvento   VARCHAR(6)   NOT NULL,
    IdItemPedido INT NULL,
    IdPedido INT NULL,
    IdProduto INT NULL,
    QuantidadeVenda INT NULL,
    TempoCalculado INT NULL,
    PRIMARY KEY (id)
);


-- -------------------------------------------------------------------
-- Triggers de auditoria (3 por tabela, 18 no total)
-- -------------------------------------------------------------------
DELIMITER $$

-- enderecos
CREATE TRIGGER tg_log_enderecos_insert AFTER INSERT ON enderecos FOR EACH ROW
    INSERT INTO log_enderecos (responsavel, dhevento, tipoEvento, IdEndereco, CEP, UF, Cidade, Bairro, Logradouro, Numero, Complemento)
    VALUES (USER(), NOW(), 'I', NEW.IdEndereco, NEW.CEP, NEW.UF, NEW.Cidade, NEW.Bairro, NEW.Logradouro, NEW.Numero, NEW.Complemento)$$

CREATE TRIGGER tg_log_enderecos_update AFTER UPDATE ON enderecos FOR EACH ROW
BEGIN
    INSERT INTO log_enderecos (responsavel, dhevento, tipoEvento, IdEndereco, CEP, UF, Cidade, Bairro, Logradouro, Numero, Complemento)
    VALUES (USER(), NOW(), 'U_OLD', OLD.IdEndereco, OLD.CEP, OLD.UF, OLD.Cidade, OLD.Bairro, OLD.Logradouro, OLD.Numero, OLD.Complemento);
    INSERT INTO log_enderecos (responsavel, dhevento, tipoEvento, IdEndereco, CEP, UF, Cidade, Bairro, Logradouro, Numero, Complemento)
    VALUES (USER(), NOW(), 'U_NEW', NEW.IdEndereco, NEW.CEP, NEW.UF, NEW.Cidade, NEW.Bairro, NEW.Logradouro, NEW.Numero, NEW.Complemento);
END$$

CREATE TRIGGER tg_log_enderecos_delete AFTER DELETE ON enderecos FOR EACH ROW
    INSERT INTO log_enderecos (responsavel, dhevento, tipoEvento, IdEndereco, CEP, UF, Cidade, Bairro, Logradouro, Numero, Complemento)
    VALUES (USER(), NOW(), 'D', OLD.IdEndereco, OLD.CEP, OLD.UF, OLD.Cidade, OLD.Bairro, OLD.Logradouro, OLD.Numero, OLD.Complemento)$$

-- cliente
CREATE TRIGGER tg_log_cliente_insert AFTER INSERT ON cliente FOR EACH ROW
    INSERT INTO log_cliente (responsavel, dhevento, tipoEvento, IdCliente, NomeRazaoSocial, TipoPessoa, CpfCnpj, Email, IdEnderecoResidencial, IdEnderecoEntrega)
    VALUES (USER(), NOW(), 'I', NEW.IdCliente, NEW.NomeRazaoSocial, NEW.TipoPessoa, NEW.CpfCnpj, NEW.Email, NEW.IdEnderecoResidencial, NEW.IdEnderecoEntrega)$$

CREATE TRIGGER tg_log_cliente_update AFTER UPDATE ON cliente FOR EACH ROW
BEGIN
    INSERT INTO log_cliente (responsavel, dhevento, tipoEvento, IdCliente, NomeRazaoSocial, TipoPessoa, CpfCnpj, Email, IdEnderecoResidencial, IdEnderecoEntrega)
    VALUES (USER(), NOW(), 'U_OLD', OLD.IdCliente, OLD.NomeRazaoSocial, OLD.TipoPessoa, OLD.CpfCnpj, OLD.Email, OLD.IdEnderecoResidencial, OLD.IdEnderecoEntrega);
    INSERT INTO log_cliente (responsavel, dhevento, tipoEvento, IdCliente, NomeRazaoSocial, TipoPessoa, CpfCnpj, Email, IdEnderecoResidencial, IdEnderecoEntrega)
    VALUES (USER(), NOW(), 'U_NEW', NEW.IdCliente, NEW.NomeRazaoSocial, NEW.TipoPessoa, NEW.CpfCnpj, NEW.Email, NEW.IdEnderecoResidencial, NEW.IdEnderecoEntrega);
END$$

CREATE TRIGGER tg_log_cliente_delete AFTER DELETE ON cliente FOR EACH ROW
    INSERT INTO log_cliente (responsavel, dhevento, tipoEvento, IdCliente, NomeRazaoSocial, TipoPessoa, CpfCnpj, Email, IdEnderecoResidencial, IdEnderecoEntrega)
    VALUES (USER(), NOW(), 'D', OLD.IdCliente, OLD.NomeRazaoSocial, OLD.TipoPessoa, OLD.CpfCnpj, OLD.Email, OLD.IdEnderecoResidencial, OLD.IdEnderecoEntrega)$$

-- telefone
CREATE TRIGGER tg_log_telefone_insert AFTER INSERT ON telefone FOR EACH ROW
    INSERT INTO log_telefone (responsavel, dhevento, tipoEvento, IdTelefone, IdCliente, Regiao, DDD, Numero, Observacao)
    VALUES (USER(), NOW(), 'I', NEW.IdTelefone, NEW.IdCliente, NEW.Regiao, NEW.DDD, NEW.Numero, NEW.Observacao)$$

CREATE TRIGGER tg_log_telefone_update AFTER UPDATE ON telefone FOR EACH ROW
BEGIN
    INSERT INTO log_telefone (responsavel, dhevento, tipoEvento, IdTelefone, IdCliente, Regiao, DDD, Numero, Observacao)
    VALUES (USER(), NOW(), 'U_OLD', OLD.IdTelefone, OLD.IdCliente, OLD.Regiao, OLD.DDD, OLD.Numero, OLD.Observacao);
    INSERT INTO log_telefone (responsavel, dhevento, tipoEvento, IdTelefone, IdCliente, Regiao, DDD, Numero, Observacao)
    VALUES (USER(), NOW(), 'U_NEW', NEW.IdTelefone, NEW.IdCliente, NEW.Regiao, NEW.DDD, NEW.Numero, NEW.Observacao);
END$$

CREATE TRIGGER tg_log_telefone_delete AFTER DELETE ON telefone FOR EACH ROW
    INSERT INTO log_telefone (responsavel, dhevento, tipoEvento, IdTelefone, IdCliente, Regiao, DDD, Numero, Observacao)
    VALUES (USER(), NOW(), 'D', OLD.IdTelefone, OLD.IdCliente, OLD.Regiao, OLD.DDD, OLD.Numero, OLD.Observacao)$$

-- produto
CREATE TRIGGER tg_log_produto_insert AFTER INSERT ON produto FOR EACH ROW
    INSERT INTO log_produto (responsavel, dhevento, tipoEvento, IdProduto, SKU, Descricao, QuantidadeProducao, DuracaoProducao, ValorUnitario, UnidadeComercial, CodigoNCM)
    VALUES (USER(), NOW(), 'I', NEW.IdProduto, NEW.SKU, NEW.Descricao, NEW.QuantidadeProducao, NEW.DuracaoProducao, NEW.ValorUnitario, NEW.UnidadeComercial, NEW.CodigoNCM)$$

CREATE TRIGGER tg_log_produto_update AFTER UPDATE ON produto FOR EACH ROW
BEGIN
    INSERT INTO log_produto (responsavel, dhevento, tipoEvento, IdProduto, SKU, Descricao, QuantidadeProducao, DuracaoProducao, ValorUnitario, UnidadeComercial, CodigoNCM)
    VALUES (USER(), NOW(), 'U_OLD', OLD.IdProduto, OLD.SKU, OLD.Descricao, OLD.QuantidadeProducao, OLD.DuracaoProducao, OLD.ValorUnitario, OLD.UnidadeComercial, OLD.CodigoNCM);
    INSERT INTO log_produto (responsavel, dhevento, tipoEvento, IdProduto, SKU, Descricao, QuantidadeProducao, DuracaoProducao, ValorUnitario, UnidadeComercial, CodigoNCM)
    VALUES (USER(), NOW(), 'U_NEW', NEW.IdProduto, NEW.SKU, NEW.Descricao, NEW.QuantidadeProducao, NEW.DuracaoProducao, NEW.ValorUnitario, NEW.UnidadeComercial, NEW.CodigoNCM);
END$$

CREATE TRIGGER tg_log_produto_delete AFTER DELETE ON produto FOR EACH ROW
    INSERT INTO log_produto (responsavel, dhevento, tipoEvento, IdProduto, SKU, Descricao, QuantidadeProducao, DuracaoProducao, ValorUnitario, UnidadeComercial, CodigoNCM)
    VALUES (USER(), NOW(), 'D', OLD.IdProduto, OLD.SKU, OLD.Descricao, OLD.QuantidadeProducao, OLD.DuracaoProducao, OLD.ValorUnitario, OLD.UnidadeComercial, OLD.CodigoNCM)$$

-- pedido
CREATE TRIGGER tg_log_pedido_insert AFTER INSERT ON pedido FOR EACH ROW
    INSERT INTO log_pedido (responsavel, dhevento, tipoEvento, IdPedido, IdCliente, DataPedido, PrazoEntrega, Status, TotalPago, NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento, TempoTotalProducao)
    VALUES (USER(), NOW(), 'I', NEW.IdPedido, NEW.IdCliente, NEW.DataPedido, NEW.PrazoEntrega, NEW.Status, NEW.TotalPago, NEW.NaturezaOperacao, NEW.IndicadorPresenca, NEW.FormaPagamento, NEW.MeioPagamento, NEW.TempoTotalProducao)$$

CREATE TRIGGER tg_log_pedido_update AFTER UPDATE ON pedido FOR EACH ROW
BEGIN
    INSERT INTO log_pedido (responsavel, dhevento, tipoEvento, IdPedido, IdCliente, DataPedido, PrazoEntrega, Status, TotalPago, NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento, TempoTotalProducao)
    VALUES (USER(), NOW(), 'U_OLD', OLD.IdPedido, OLD.IdCliente, OLD.DataPedido, OLD.PrazoEntrega, OLD.Status, OLD.TotalPago, OLD.NaturezaOperacao, OLD.IndicadorPresenca, OLD.FormaPagamento, OLD.MeioPagamento, OLD.TempoTotalProducao);
    INSERT INTO log_pedido (responsavel, dhevento, tipoEvento, IdPedido, IdCliente, DataPedido, PrazoEntrega, Status, TotalPago, NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento, TempoTotalProducao)
    VALUES (USER(), NOW(), 'U_NEW', NEW.IdPedido, NEW.IdCliente, NEW.DataPedido, NEW.PrazoEntrega, NEW.Status, NEW.TotalPago, NEW.NaturezaOperacao, NEW.IndicadorPresenca, NEW.FormaPagamento, NEW.MeioPagamento, NEW.TempoTotalProducao);
END$$

CREATE TRIGGER tg_log_pedido_delete AFTER DELETE ON pedido FOR EACH ROW
    INSERT INTO log_pedido (responsavel, dhevento, tipoEvento, IdPedido, IdCliente, DataPedido, PrazoEntrega, Status, TotalPago, NaturezaOperacao, IndicadorPresenca, FormaPagamento, MeioPagamento, TempoTotalProducao)
    VALUES (USER(), NOW(), 'D', OLD.IdPedido, OLD.IdCliente, OLD.DataPedido, OLD.PrazoEntrega, OLD.Status, OLD.TotalPago, OLD.NaturezaOperacao, OLD.IndicadorPresenca, OLD.FormaPagamento, OLD.MeioPagamento, OLD.TempoTotalProducao)$$

-- item_pedido
CREATE TRIGGER tg_log_item_pedido_insert AFTER INSERT ON item_pedido FOR EACH ROW
    INSERT INTO log_item_pedido (responsavel, dhevento, tipoEvento, IdItemPedido, IdPedido, IdProduto, QuantidadeVenda, TempoCalculado)
    VALUES (USER(), NOW(), 'I', NEW.IdItemPedido, NEW.IdPedido, NEW.IdProduto, NEW.QuantidadeVenda, NEW.TempoCalculado)$$

CREATE TRIGGER tg_log_item_pedido_update AFTER UPDATE ON item_pedido FOR EACH ROW
BEGIN
    INSERT INTO log_item_pedido (responsavel, dhevento, tipoEvento, IdItemPedido, IdPedido, IdProduto, QuantidadeVenda, TempoCalculado)
    VALUES (USER(), NOW(), 'U_OLD', OLD.IdItemPedido, OLD.IdPedido, OLD.IdProduto, OLD.QuantidadeVenda, OLD.TempoCalculado);
    INSERT INTO log_item_pedido (responsavel, dhevento, tipoEvento, IdItemPedido, IdPedido, IdProduto, QuantidadeVenda, TempoCalculado)
    VALUES (USER(), NOW(), 'U_NEW', NEW.IdItemPedido, NEW.IdPedido, NEW.IdProduto, NEW.QuantidadeVenda, NEW.TempoCalculado);
END$$

CREATE TRIGGER tg_log_item_pedido_delete AFTER DELETE ON item_pedido FOR EACH ROW
    INSERT INTO log_item_pedido (responsavel, dhevento, tipoEvento, IdItemPedido, IdPedido, IdProduto, QuantidadeVenda, TempoCalculado)
    VALUES (USER(), NOW(), 'D', OLD.IdItemPedido, OLD.IdPedido, OLD.IdProduto, OLD.QuantidadeVenda, OLD.TempoCalculado)$$

DELIMITER ;

-- Conferência: lista as triggers criadas.
SELECT TRIGGER_NAME, EVENT_MANIPULATION AS evento, ACTION_TIMING AS momento, EVENT_OBJECT_TABLE AS tabela
FROM information_schema.TRIGGERS
WHERE TRIGGER_SCHEMA = 'cronosart_db'
ORDER BY EVENT_OBJECT_TABLE, ACTION_TIMING, EVENT_MANIPULATION, ACTION_ORDER;
