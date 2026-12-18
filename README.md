# CronosArt: banco de dados com controle de acesso, triggers e transações

Projeto em grupo da disciplina **Análise e Modelagem de Banco de Dados** do curso de Análise e Desenvolvimento de Sistemas da **USCS** (Universidade Municipal de São Caetano do Sul), atividade AF2.

O sistema é o mesmo do nosso Projeto de Extensão, o CronosArt. A atividade pedia para mostrar três recursos de banco de dados funcionando juntos no MySQL 8: controle de acesso multiusuário, triggers e transações.

**Em resumo:** cada perfil só faz o que pode, e um pedido com erro não deixa nada gravado pela metade. A minha parte no grupo foi o controle de acesso. Depois da entrega, continuei sozinho com o usuário de backup, o plano de produção e o cliente em Python.

## Objetivo

O CronosArt é um sistema de gestão de produção para pequenos ateliês de artesanato geek, que fazem chaveiros, pins e bottons personalizados sob encomenda. Ele cruza os pedidos (produto, quantidade e prazo) com o tempo de fabricação de cada produto e monta uma fila de produção pelo prazo, com 30% de margem de segurança no tempo.

No Projeto de Extensão o banco era SQLite, com uma única usuária. Para a AF2 o banco foi portado para MySQL 8 e o acesso foi dividido em três perfis que um ateliê em crescimento teria:

| Usuário | Role | Papel no ateliê |
|---|---|---|
| gestora_cronos | Administrador | Dona do ateliê, controle total |
| artesao_producao | Operacional | Registra pedidos e atualiza a produção |
| assistente_vendas | Consulta | Consulta clientes, produtos e pedidos, sem ver dados pessoais |
| backup_cronos | Backup | Só lê o banco para fazer a cópia de segurança (criado depois da entrega) |

## Tecnologias

- MySQL 8.4
- SQL: DDL, views, roles, triggers, stored procedures, funções, transações e JSON_TABLE
- Python (básico), com mysql-connector-python, num cliente simples de linha de comando

## Modelo do banco

```mermaid
erDiagram
    ENDERECOS ||--o{ CLIENTE : "residencial / entrega"
    CLIENTE ||--o{ TELEFONE : "tem"
    CLIENTE ||--o{ PEDIDO : "faz"
    PEDIDO ||--|{ ITEM_PEDIDO : "contém"
    PRODUTO ||--o{ ITEM_PEDIDO : "aparece em"

    ENDERECOS {
        int IdEndereco PK
        varchar CEP
        char UF
        varchar Cidade
        varchar Bairro
        varchar Logradouro
        varchar Numero
        varchar Complemento
    }
    CLIENTE {
        int IdCliente PK
        varchar NomeRazaoSocial
        char TipoPessoa "F ou J"
        varchar CpfCnpj UK
        varchar Email
        int IdEnderecoResidencial FK
        int IdEnderecoEntrega FK
    }
    TELEFONE {
        int IdTelefone PK
        int IdCliente FK
        varchar Regiao
        char DDD
        varchar Numero
        varchar Observacao
    }
    PRODUTO {
        int IdProduto PK
        varchar SKU UK
        varchar Descricao
        int QuantidadeProducao "tamanho do lote"
        int DuracaoProducao "minutos por lote"
        decimal ValorUnitario
        varchar UnidadeComercial
        varchar CodigoNCM
    }
    PEDIDO {
        int IdPedido PK
        int IdCliente FK
        date DataPedido
        date PrazoEntrega
        varchar Status
        decimal TotalPago
        varchar NaturezaOperacao
        int IndicadorPresenca
        int FormaPagamento
        int MeioPagamento
        int TempoTotalProducao "mantido por trigger"
    }
    ITEM_PEDIDO {
        int IdItemPedido PK
        int IdPedido FK
        int IdProduto FK
        int QuantidadeVenda
        int TempoCalculado "calculado por trigger"
    }
```

São 6 tabelas. O relacionamento N:N entre pedido e produto fica na tabela associativa `item_pedido`. Além delas existem 6 tabelas de log (`log_<tabela>`), uma para cada tabela, que guardam quem fez cada alteração e quando.

O que foi criado para a AF2: a coluna `pedido.TempoTotalProducao`, o CHECK em produto (lote e duração maiores que zero), as roles, os usuários, as views, as triggers, as tabelas de log e as procedures.

## Controle de acesso

| Objeto | Administrador | Operacional | Consulta | Backup |
|---|---|---|---|---|
| Tabelas do sistema | ALL PRIVILEGES | SELECT, INSERT, UPDATE | sem acesso | SELECT |
| Tabelas de log | ALL PRIVILEGES | sem acesso | sem acesso | SELECT |
| Views de consulta | ALL PRIVILEGES | sem acesso | SELECT | SHOW VIEW |
| View do plano de produção | ALL PRIVILEGES | SELECT | SELECT | SHOW VIEW |
| Procedure sp_inserir_pedido | ALL PRIVILEGES | EXECUTE | sem acesso | SHOW_ROUTINE |
| DELETE e DDL | permitido | negado | negado | negado |

- O artesão não recebe DELETE porque um DELETE errado apagaria o histórico de pedidos. Também não lê o log, para não ver nem alterar o rastro das próprias ações.
- A assistente só lê por views que escondem CPF/CNPJ, e-mail, endereço, telefone, valor pago e código NCM. As views usam `SQL SECURITY DEFINER`, então ela lê a view sem ter acesso às tabelas.
- O usuário de backup recebe só o que o `mysqldump` precisa: `SELECT`, `SHOW VIEW` e `TRIGGER` no banco e `SHOW_ROUTINE` para copiar as procedures. Ele não recebe `LOCK TABLES`, porque o dump é feito com `--single-transaction`, que lê uma foto consistente das tabelas sem travar quem está trabalhando. Testei o dump com esse usuário e ele copiou as 13 tabelas, as procedures, a função e as triggers. Qualquer UPDATE ou DROP feito com ele dá erro de permissão.

```
mysqldump -u backup_cronos -p --single-transaction --no-tablespaces --routines --triggers cronosart_db > backup_cronosart.sql
```

## Triggers

| Trigger | Momento | O que faz |
|---|---|---|
| trg_validar_prazo_pedido | BEFORE INSERT em pedido | Recusa prazo de entrega no passado com `SIGNAL SQLSTATE '45000'` |
| trg_calcular_tempo_item | BEFORE INSERT em item_pedido | Recusa quantidade menor ou igual a zero e produto inexistente. Calcula o tempo do item: (quantidade / lote) x duração do lote + 30% |
| trg_atualizar_tempo_pedido | AFTER INSERT em item_pedido | Atualização derivada: soma o tempo do item no `TempoTotalProducao` do pedido |
| tg_log_&lt;tabela&gt;_insert / _update / _delete | AFTER INSERT, UPDATE e DELETE | Auditoria: grava `USER()`, data e hora e os valores da linha. No UPDATE grava o antes (OLD) e o depois (NEW) |

## Transações

A procedure `sp_inserir_pedido` recebe o pedido e a lista de itens em JSON e grava tudo em uma única transação. Ela usa `START TRANSACTION`, trava o cliente com `SELECT ... FOR SHARE` e tem um `DECLARE EXIT HANDLER FOR SQLEXCEPTION` que faz `ROLLBACK` em qualquer erro. Assim, se o segundo item falhar, o pedido e o primeiro item também são desfeitos.

| Cenário | Resultado | Propriedade ACID |
|---|---|---|
| 1. Pedido com 2 itens válidos | COMMIT: itens com 104 e 52 min, pedido com 156 min | Durabilidade |
| 2. Quantidade negativa no 2º item | ROLLBACK: pedido e 1º item também somem | Atomicidade |
| 3. Produto inexistente | ROLLBACK | Consistência |
| 4. Prazo de entrega no passado | ROLLBACK | Consistência |
| 5. Cliente inexistente | ROLLBACK | Consistência e integridade referencial |
| 6. SAVEPOINT | 2 itens e 53 min antes do `ROLLBACK TO SAVEPOINT`, 1 item e 21 min depois, e então COMMIT | Rollback parcial |
| 7. Cancelamento por engano | `ROLLBACK` manual devolve o status original | Atomicidade |

O isolamento vem do `FOR SHARE` no cliente e do nível padrão do InnoDB (REPEATABLE READ).

## Planejamento da produção

O `TempoTotalProducao` do pedido diz quantos minutos ele leva, mas a artesã precisa saber quando começar. O script `06_planejamento.sql` transforma esse tempo numa data:

- jornada de 8 horas (480 minutos) por dia de trabalho;
- sábado, domingo e feriado nacional não contam (os feriados ficam na tabela `feriado`);
- a produção termina no dia útil anterior ao prazo, para dar tempo de embalar e entregar.

A função `fn_data_inicio_producao` volta no calendário a partir do prazo, um dia por vez, descontando só os dias de trabalho. A view `vw_plano_producao` usa a função e mostra cada pedido aberto com a data de início e uma situação: no prazo, começar hoje, atrasado ou em produção.

| Prazo | Minutos | Dias de trabalho | Início |
|---|---|---|---|
| seg 14/12/2026 | 200 | 1 | sex 11/12 |
| seg 14/12/2026 | 1170 | 3 | qua 09/12 |
| seg 14/12/2026 | 2000 | 5 | seg 07/12 |
| seg 28/12/2026 | 200 | 1 | qui 24/12 (pula o fim de semana e o Natal) |

## Cliente em Python

O código do aplicativo do Projeto de Extensão ficou com o grupo. Para mostrar o banco sendo usado por um programa, fiz um cliente simples em Python (`app/cronosart.py`). Ele não substitui o aplicativo: é um menu de linha de comando com três opções (ver o plano de produção, registrar pedido e mudar o status).

A pessoa entra com o próprio usuário do MySQL, e quem decide o que ela pode fazer é o banco. O programa só traduz os erros:

```
artesao_producao  -> registrar pedido com quantidade 0
O banco recusou: A quantidade do item deve ser maior que zero.

assistente_vendas -> registrar pedido
Seu perfil não tem permissão para fazer isso.
```

## Como executar

Precisa de MySQL 8.0 ou superior. Rode os scripts 01 a 04 em sequência como root:

```
mysql -u root -p --default-character-set=utf8mb4 < sql/01_estrutura.sql
mysql -u root -p --default-character-set=utf8mb4 < sql/02_seguranca.sql
mysql -u root -p --default-character-set=utf8mb4 < sql/03_triggers.sql
mysql -u root -p --default-character-set=utf8mb4 < sql/04_transacoes.sql
mysql -u root -p --default-character-set=utf8mb4 < sql/06_planejamento.sql
```

Depois siga o `sql/05_testes.sql`. Ele é dividido em quatro partes, cada uma rodada com um usuário diferente (artesão, assistente, gestora e backup). As senhas dos usuários estão no script 02 e servem só para este banco de testes local.

Arquivos:

- `sql/01_estrutura.sql`: tabelas, view da fila de produção e dados de teste (todos fictícios)
- `sql/02_seguranca.sql`: views de consulta, roles, usuários, privilégios, SHOW GRANTS e REVOKE
- `sql/03_triggers.sql`: triggers de regra de negócio, tabelas de log e triggers de auditoria
- `sql/04_transacoes.sql`: procedures e os 7 cenários de transação
- `sql/05_testes.sql`: roteiro integrado com os quatro perfis
- `sql/06_planejamento.sql`: tabela de feriados, função da data de início e view do plano de produção
- `app/cronosart.py`: cliente simples em Python (instale com `pip install -r requirements.txt` e rode `python app/cronosart.py`)
- `docs/`: saída real da execução de cada script

## Exemplos de resultado

**Negação de acesso.** O artesão tenta apagar um pedido, e a assistente tenta ler a tabela de clientes:

```
ERROR 1142 (42000): DELETE command denied to user 'artesao_producao'@'localhost' for table 'pedido'
ERROR 1142 (42000): SELECT command denied to user 'assistente_vendas'@'localhost' for table 'cliente'
```

**Rollback pela procedure.** O 2º item tem quantidade zero. As contagens antes e depois são iguais:

```
ERROR 1644 (45000): A quantidade do item deve ser maior que zero.
PedidosAntes = 6, ItensAntes = 10  ->  PedidosDepois = 6, ItensDepois = 10
```

**Log de auditoria.** Consulta da gestora mostrando o que o artesão fez em um pedido:

| id | responsavel | tipoEvento | IdPedido | Status | TempoTotalProducao |
|---|---|---|---|---|---|
| 17 | artesao_producao@localhost | I | 8 | Recebido | 0 |
| 19 | artesao_producao@localhost | U_NEW | 8 | Recebido | 117 |
| 21 | artesao_producao@localhost | U_NEW | 8 | Recebido | 221 |
| 23 | artesao_producao@localhost | U_NEW | 8 | Em producao | 221 |

O pedido nasce com tempo 0, cada item soma o seu tempo pela trigger de atualização, e depois o artesão muda o status. O pedido que falhou não aparece no log, porque o ROLLBACK desfaz também as linhas de auditoria.

## Equipe

Trabalho feito em grupo de sete integrantes, com cada pessoa responsável por uma parte (estrutura, segurança, triggers, transações, testes, relatório e vídeo). A minha parte foi o script 02: roles, usuários e privilégios.

Os scripts originais da entrega se perderam. Esta versão foi refeita a partir do relatório técnico entregue, com o mesmo modelo e as mesmas regras. Ela também já inclui os ajustes apontados na correção: a trigger de atualização derivada do tipo AFTER INSERT e o uso de SAVEPOINT dentro do script 04.

Depois da entrega continuei o projeto sozinho: o usuário de backup, o planejamento da produção (script 06) e o cliente em Python.

## O que aprendi

Minha parte no grupo foi o controle de acesso:

- Criar roles e usuários e pensar em quais privilégios cada perfil precisa, seguindo o princípio do menor privilégio.
- Usar views com `SQL SECURITY DEFINER` para liberar só algumas colunas, sem dar acesso às tabelas.
- Conferir privilégios com `SHOW GRANTS`, retirar com `REVOKE` e testar a negação de acesso com o próprio usuário.

Com o resto do grupo também entendi como as triggers e as transações trabalham juntas: o ROLLBACK desfaz o que as triggers fizeram e até as linhas de log.

Na parte que fiz depois:

- Descobrir quais privilégios o `mysqldump` realmente precisa e testar o backup com um usuário que só tem esses.
- Escrever uma função com laço (`WHILE`) que consulta uma tabela, e por isso precisa ser `READS SQL DATA`.
- Ligar um programa em Python ao MySQL e deixar o banco cuidar das permissões e das regras.
