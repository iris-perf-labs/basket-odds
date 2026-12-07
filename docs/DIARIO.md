# Diario de desenvolvimento - Basket Odds

Registro do que foi feito, por que, o que deu errado e como resolvemos. Serve de base para o roteiro do
video, para o artigo no Developer Community e para a secao de desafios do README.

---

## 07/12/2026 (segunda) - Dia 1: entender o problema antes de escrever codigo

### A pergunta do concurso

"Would Sam use this on a Monday morning in December?" O Sam e gerente do armazem da CrunchCo, que monta
cestas de Natal. Tres problemas: fornecedores atrasados, estoque vencendo e umidade.

### O que os outros estao fazendo

Antes de decidir a ideia, olhamos os 5 apps ja inscritos e mais 6 repositorios publicos do concurso.
Quase todos montam um "Monday brief": uma pagina com listas (fornecedor atrasado, lote a separar,
alerta de umidade). Ninguem mede incerteza, ninguem mostra o efeito de uma acao antes de toma-la.

Decisao: em vez de mais uma lista, responder "quais pedidos das lojas vao chegar a tempo, com que
chance, e o que eu faco hoje para salvar os que nao vao?". E provar cada numero (backtest, rastreio ate
a linha do dado, painel de saude dos dados).

### Primeira olhada nos dados (antes de subir o SCO)

Rodamos uma analise rapida em pandas sobre os 17 CSVs, com "hoje" = 11/12/2026:

```
Candy Canes (PART001): 70 unidades em 8 lotes
  -> a cesta Peppermint Lovers usa 2 por cesta
Lotes vencidos ainda em estoque: 8
Lotes que vencem em ate 21 dias: 54 de 120

Atraso contra a data PEDIDA (entregas ja feitas):
  SUP-0002 Golden Oven Bakery      36% atrasadas
  SUP-0005 Prairie Crunch Snacks   40% atrasadas
  os outros quatro                 3% a 11%
Contra a data COMPROMETIDA, todos ficam entre 33% e 44%.
```

Primeira decisao de negocio que vamos ter que deixar explicita: "no prazo" contra qual data? A
comprometida mostra que todo mundo atrasa igual; a pedida mostra quem realmente prejudica o Sam.

### Subindo o Supply Chain Orchestrator


Problemas que apareceram e como resolvemos:

| Problema | Sintoma | Solucao |
|---|---|---|
| Senhas padrao expiradas | toda chamada REST responde 401 | `Security.Users.UnExpireUserPasswords` |
| Analytics desligado em /csp/sc | paginas de BI respondem 403 | `DeepSeeEnabled = 1` na aplicacao |
| O carregador do SCO ignora BOM.csv | lista de itens das cestas vazia | reescrever os cabecalhos e usar `LoadBOM` |

Carga conferida:

```
LoadData secs: 71.35
SupplyShipment: 1777   PurchaseOrder: 1510   SalesOrder: 3620
ProductInventory: 120  BOM: 39               SalesOrderLine: 7161
```

Outras descobertas:

- O Python embutido no IRIS (3.12.3) ja vem com numpy 2.5.1 e pandas 2.2.2. A simulacao pode rodar
  dentro do banco sem instalar nada.
- Com os dados carregados o SCO usa cerca de 900 MB de RAM.
- Reiniciar o container traz de volta dados, producao de integracao e cubos.
- O SCO vem com 8 cubos e nenhum KPI. O cubo de remessas ja separa "entregue antes ou depois da data
  comprometida" e "da data pedida".
- A imagem tem servidor web proprio na porta 52773. Da para entregar tudo em um container so, sem o
  webgateway separado do exemplo oficial. Menos coisa para o jurado subir.

### Etapa 1: instalacao de um comando

Objetivo: o jurado clona, roda um comando e tem tudo pronto, sem passo manual.

Escolhas:

- O dataset e baixado no build a partir de um commit fixo do repositorio oficial, e cada arquivo e
  conferido por SHA-256. Se a organizacao mudar os dados, o nosso app continua carregando exatamente o
  que testamos. (Primeiro conferimos que o hash do arquivo baixado do GitHub e igual ao da copia local.)
- O instalador confere a contagem de linhas de 13 tabelas e falha alto se algo nao bater.
- As portas ficam presas em 127.0.0.1 por padrao: nada fica exposto na rede sem querer.

Primeiro build: passou, com a linha que o instalador imprime no fim:

```
Security: passwords unexpired, analytics enabled on /csp/sc
Dataset: SupplyShipment=1777, SupplyShipmentLine=2786, PurchaseOrder=1510, PurchaseOrderLine=2974,
         SalesOrder=3620, SalesOrderLine=7161, SalesShipment=4204, ProductInventory=120, BOM=39, ...
CHECK: OK
```


```
Allocated 5082MB shared memory
3986MB global buffers, 398MB routine buffers
```

Correcao: o build ajusta o `iris.cpf` antes do primeiro start e fixa o cache em 512 MB (o dataset
inteiro cabe com folga). A primeira tentativa usou `iris merge`, que falhou porque so funciona com a

Resultado do build limpo (sem cache):

```
512MB global buffers, 128MB routine buffers
Dataset: loaded in 20 s
CHECK: OK
```

Memoria do container rodando: 319 MB (antes: 5 GB reservados).

### Revisao da etapa 1

O que esta bom:

- Um comando (`docker compose up -d --build`), sem passo manual; dados conferidos por hash e por
  contagem; falha alta se algo nao bater.
- Um container so; portas so em 127.0.0.1 (testado: da rede local nao responde).
- Memoria fixa e baixa.

Furos encontrados e o que fazer:

| Furo | Risco | Quando resolver |
|---|---|---|
| Usuario e senha padrao (SuperUser/SYS) | demo publica aberta | etapa 7: usuario so de leitura para a demo |
| Nao ha um comando de conferencia para o jurado rodar depois | dificil provar que instalou certo | etapa 9: `check` que roda as conferencias de todas as etapas |
| README ainda nao existe | | etapa 10 (rascunho antes, para nao acumular) |
| Build precisa de internet (baixa o dataset) | sem rede, sem build | aceitavel: depois do build tudo funciona offline; documentar |

---

## 07/12/2026 (segunda, tarde) - Etapa 2: pontualidade dos fornecedores (tarefa 1)

### A decisao: "no prazo" contra qual data, e como contar

Tres escolhas que outra empresa poderia fazer diferente. Ficam escritas aqui, na tela e no README:

1. **Dia, nao hora.** Uma entrega das 15h no dia pedido esta no prazo. O cubo do SCO compara em horas,
   e uma carga que chega a tarde vira "atrasada" por umas horas no mesmo dia. Para o Sam montar cesta, o
   que conta e o dia.
2. **Contra a data pedida (principal) e contra a prometida (secundaria).** A pedida mostra quem
   realmente prejudica o Sam: a Golden Oven e a Prairie Crunch ficam em 64% e 60%, os outros acima de
   89%. Contra a prometida todo mundo fica entre 56% e 68%, ou seja, os fornecedores prometem datas que
   nao cumprem, mas entregam dentro do que o armazem pediu. Mostramos as duas, com o motivo.
3. **So entregas ja feitas entram na conta.** Remessa ainda aberta nao esta nem no prazo nem atrasada.
   Ela aparece separada como "em transito" ou "vencida" (passou da data e ainda nao chegou).

E o "hoje" e fixo em 11/12/2026, configuravel. O cubo pronto do SCO compara remessas em transito com o
relogio real: na semana de votacao os numeros dele ja seriam outros. Os nossos nao mudam.

### O que foi feito

- `BasketOdds.Config`: guarda a data de negocio (padrao 2026-12-11).
- `BasketOdds.Cube.Fn`: funcoes que classificam cada remessa (OnTime, Late, Overdue, InTransit,
  NoTarget) por dia de calendario.
- Cubo proprio `BOSupplierDelivery` sobre `SC.Data.SupplyShipment`: fornecedor, entregue ou aberta,
  chegada contra pedida, chegada contra prometida, data de chegada, media de dias de atraso.
- Dois Business KPIs registrados pelo instalador: `SupplierOnTimeRequested` e
  `SupplierOnTimeCommitted` (percentual, base = entregues, quebra por fornecedor, alerta abaixo de 90,
  critico abaixo de 80).
- O instalador confere o cubo contra uma consulta SQL independente, fornecedor por fornecedor, e falha
  se qualquer numero nao bater.

### Como ficou (REST do proprio SCO)

`GET /api/SC/scbi/v1/kpi/values/SupplierOnTimeRequested?expandDimension=supplier`

| Fornecedor | Entregues | No prazo (pedida) | % real | SCO mostra | No prazo (prometida) | % |
|---|---|---|---|---|---|---|
| North Pole Confections | 304 | 287 | 94,4 | 95 | 169 | 55,6 |
| Golden Oven Bakery | 292 | 186 | 63,7 | 64 | 165 | 56,5 |
| Cocoa Ridge Chocolatiers | 276 | 247 | 89,5 | 90 | 185 | 67,0 |
| Harvest Hollow Nut Co. | 259 | 240 | 92,7 | 93 | 160 | 61,8 |
| Prairie Crunch Snacks | 267 | 159 | 59,6 | 60 | 153 | 57,3 |
| Ribbon & Box Packaging | 269 | 262 | 97,4 | 98 | 162 | 60,2 |
| **Total** | **1667** | **1381** | **82,8** | **83** | **994** | **59,6** |

Bate linha por linha com a analise em pandas do dia 1, feita fora do IRIS.

Remessas por situacao (linhas: contra prometida; colunas: contra pedida):

```
                 InTransit   Late   OnTime   Overdue
InTransit               84      .        .         4
Late                     .    151      522         .
OnTime                   .    135      859         .
Overdue                  3      .        .        19
```

### O que deu errado no caminho

| Problema | Sintoma | Solucao |
|---|---|---|
| A API de KPI do SCO foi feita para REST | chamada de dentro do IRIS cai em `<UNDEFINED> %response` | criar um `%CSP.Response` antes e ler o status HTTP dele |
| `GetKpiIdByName` devolve -1 quando nao existe | o instalador tentava atualizar um KPI inexistente (404) | testar `> 0`, nao "verdadeiro" |
| SQL agrupa texto em maiusculas | cubo "Golden Oven Bakery" contra SQL "GOLDEN OVEN BAKERY" | `%EXACT(s.name)` |
| **A conferencia passava mesmo errada** | mudamos a data para 01/12 sem reconstruir o cubo e o CHECK continuou OK | em modo logico a data SQL e um numero (`$horolog`); passavamos texto e o filtro nao filtrava nada. Agora passa o numero, e o teste negativo falha como deveria |

O ultimo e o que mais importa: uma conferencia que nunca falha nao confere nada. Por isso todo CHECK
novo vai ganhar um teste negativo (estragar de proposito e ver falhar).

Detalhe que aparece na tabela acima: o SCO arredonda percentual sempre para cima (bug conhecido). A
Cocoa Ridge tem 89,5% e o SCO mostra 90, ou seja, cai exatamente fora da faixa de alerta. Na nossa
tela vamos mostrar o numero com uma casa decimal, calculado das contagens brutas que a propria API
devolve (`rawValue` / `baseValue`).

### Build limpo da etapa 2

```
Cube: BOSupplierDelivery built
KPI: SupplierOnTimeRequested created
KPI: SupplierOnTimeCommitted created
CHECK: OK
```


### Revisao da etapa 2 e do conjunto 1-2

- Numeros conferidos contra SQL independente e contra pandas, com teste negativo. OK.
- Nada usa o relogio real na regra de negocio (busca por `$h`, `now`, `GETDATE`). OK.
- KPIs com valor diferente de zero, chaves lidas do cubo construido. OK.
- Instalador rodado duas vezes seguidas: na segunda, dados pulados e KPIs atualizados. OK.
- Todo codigo em `BasketOdds.*`. OK.
- Furo: a conferencia dos valores pela REST ainda e manual (curl). Vai para o `smoke.sh` da etapa 9.
- Furo: o SCO arredonda percentual para cima; registrado, a nossa tela usa as contagens brutas.
