"""Cliente simples do CronosArt em Python, usando o banco MySQL.

Mostra como um aplicativo usa este banco: cada pessoa entra com o próprio usuário do
MySQL e só consegue fazer o que o perfil dela permite. Quem bloqueia o que não é
permitido é o banco, não o programa.

Uso:
    pip install -r requirements.txt
    python app/cronosart.py

A senha pode ser digitada na hora ou passada na variável de ambiente CRONOS_SENHA.
"""
import getpass
import json
import os
from datetime import date, timedelta

import mysql.connector
from mysql.connector import errorcode

BANCO = "cronosart_db"


def conectar():
    usuario = input("Usuário do MySQL: ").strip()
    senha = os.environ.get("CRONOS_SENHA") or getpass.getpass("Senha: ")
    return mysql.connector.connect(host="localhost", user=usuario, password=senha, database=BANCO)


def mostrar_tabela(colunas, linhas):
    if not linhas:
        print("(nenhum registro)")
        return
    textos = [[("" if v is None else str(v)) for v in linha] for linha in linhas]
    larguras = [max(len(c), *(len(l[i]) for l in textos)) for i, c in enumerate(colunas)]
    print("  ".join(c.ljust(larguras[i]) for i, c in enumerate(colunas)))
    print("  ".join("-" * l for l in larguras))
    for l in textos:
        print("  ".join(v.ljust(larguras[i]) for i, v in enumerate(l)))


def plano_producao(con):
    cur = con.cursor()
    cur.execute("SELECT IdPedido, Cliente, Status, PrazoEntrega, MinutosDeProducao, InicioProducao, Situacao "
                "FROM vw_plano_producao")
    mostrar_tabela([d[0] for d in cur.description], cur.fetchall())
    cur.close()


def registrar_pedido(con):
    id_cliente = int(input("Id do cliente: "))
    dias = int(input("Prazo de entrega em quantos dias a partir de hoje: "))
    itens = []
    while True:
        id_produto = input("Id do produto (Enter para terminar): ").strip()
        if not id_produto:
            break
        quantidade = int(input("Quantidade: "))
        itens.append({"IdProduto": int(id_produto), "Quantidade": quantidade})
    if not itens:
        print("Pedido sem itens, nada foi gravado.")
        return
    prazo = date.today() + timedelta(days=dias)
    cur = con.cursor()
    # A procedure grava o pedido e os itens numa transação só. Se um item falhar,
    # ela desfaz tudo e o erro volta para cá.
    resultado = cur.callproc("sp_inserir_pedido",
                             (id_cliente, prazo, "Venda de mercadoria", 1, 1, 1, json.dumps(itens), 0))
    id_pedido = resultado[-1]
    cur.execute("SELECT TempoTotalProducao FROM pedido WHERE IdPedido = %s", (id_pedido,))
    minutos = cur.fetchone()[0]
    cur.close()
    print(f"Pedido {id_pedido} gravado, com {minutos} minutos de produção.")


def mudar_status(con):
    id_pedido = int(input("Id do pedido: "))
    status = input("Novo status (Recebido, Em producao, Concluido, Entregue, Cancelado): ").strip()
    cur = con.cursor()
    cur.execute("UPDATE pedido SET Status = %s WHERE IdPedido = %s", (status, id_pedido))
    con.commit()
    print("Status alterado." if cur.rowcount else "Pedido não encontrado.")
    cur.close()


def main():
    try:
        con = conectar()
    except mysql.connector.Error as erro:
        if erro.errno == errorcode.ER_ACCESS_DENIED_ERROR:
            print("Usuário ou senha incorretos.")
        else:
            print(f"Não consegui conectar: {erro}")
        return

    opcoes = {"1": ("Ver o plano de produção", plano_producao),
              "2": ("Registrar um pedido", registrar_pedido),
              "3": ("Mudar o status de um pedido", mudar_status)}
    while True:
        print()
        for chave, (texto, _) in opcoes.items():
            print(f"{chave} - {texto}")
        print("0 - Sair")
        escolha = input("Opção: ").strip()
        if escolha == "0":
            break
        if escolha not in opcoes:
            print("Opção inválida.")
            continue
        try:
            opcoes[escolha][1](con)
        except mysql.connector.Error as erro:
            # 1142 e 1370: o perfil do usuário não tem permissão na tabela ou na procedure.
            # 1644: uma trigger ou a procedure recusou o dado (SIGNAL SQLSTATE '45000').
            if erro.errno in (errorcode.ER_TABLEACCESS_DENIED_ERROR, errorcode.ER_PROCACCESS_DENIED_ERROR):
                print("Seu perfil não tem permissão para fazer isso.")
            elif erro.errno == 1644:
                print(f"O banco recusou: {erro.msg}")
            else:
                print(f"Erro do banco: {erro.msg}")
            con.rollback()
        except ValueError:
            print("Digite só números nos campos de id, prazo e quantidade.")
    con.close()


if __name__ == "__main__":
    main()
