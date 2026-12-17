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

Imagem `supplychainorchestrator-community:2026.1-1.7.3` (5,7 GB), subida primeiro com o compose do
exemplo oficial, so para explorar o modelo de dados e as APIs antes de escrever nosso codigo.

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

Olhando o `messages.log` achamos uma coisa que vale para qualquer maquina: o IRIS reserva por padrao
25% da RAM do computador para cache. Num notebook de 16 GB sao 4-5 GB so para um dataset que cabe em
poucas centenas de MB:

```
Allocated 5082MB shared memory
3986MB global buffers, 398MB routine buffers
```

Correcao: o build ajusta o `iris.cpf` antes do primeiro start e fixa o cache em 512 MB (o dataset
inteiro cabe com folga). A primeira tentativa usou `iris merge`, que falhou porque so funciona com a
instancia ligada; editar as duas linhas do arquivo antes de ligar e mais simples e previsivel. Assim o
app se comporta igual na maquina do jurado e na demo, nao importa quanta RAM ela tenha.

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
| Nao dizemos quanto tempo esperar ate o app responder | jurado acha que travou | medir build e subida antes de 18/12 e escrever no README quanto esperar e como saber que esta pronto |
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

Os valores dos KPIs pela REST do container novo sao os mesmos da tabela acima.

### Revisao da etapa 2 e do conjunto 1-2

- Numeros conferidos contra SQL independente e contra pandas, com teste negativo. OK.
- Nada usa o relogio real na regra de negocio (busca por `$h`, `now`, `GETDATE`). OK.
- KPIs com valor diferente de zero, chaves lidas do cubo construido. OK.
- Instalador rodado duas vezes seguidas: na segunda, dados pulados e KPIs atualizados. OK.
- Todo codigo em `BasketOdds.*`. OK.
- Furo: a conferencia dos valores pela REST ainda e manual (curl). Vai para o `smoke.sh` da etapa 9.
- Furo: o SCO arredonda percentual para cima; registrado, a nossa tela usa as contagens brutas.
- Furo do conjunto: ainda nao dizemos no README quanto tempo esperar ate o app responder (herdado da etapa 1).

---

## 07/12/2026 (segunda, noite) - Etapa 3: qual lote sai primeiro (tarefa 2)

### O pedido e a regra

A tarefa pede uma API que recebe um item e devolve o lote em estoque que vence primeiro, pulando os
vencidos e os que vencem "nas proximas 3 semanas". Regra que adotamos:

- o lote tem quantidade acima de zero;
- nao venceu na data de negocio (11/12/2026);
- vence **depois** de 01/01/2027, ou seja, mais de 21 dias depois de hoje;
- entre os que passam, sai o que vence primeiro; empate decide pelo id do lote, para a resposta nunca
  mudar entre uma chamada e outra.

### A decisao da fronteira

Tres lotes vencem exatamente no dia 21 (01/01/2027): Gingerbread Cookies (70 un.), Milk Chocolate
Truffles (2900 un.) e Honey Roasted Cashews (410 un.). Alguem perguntou no forum do concurso se esse
lote "ja e cedo demais" e a organizacao nao respondeu ate hoje.

Escolhemos: **vencer no dia 21 e cedo demais**. "Nas proximas 3 semanas" inclui o dia 21, e em
comida e melhor errar para o lado seguro: a cesta ainda vai ser entregue e ficar na casa de alguem.
Como e uma escolha, ela aparece escrita em toda resposta (`rule`, `shipOnlyIfExpiresAfter`) e da para
mudar na chamada com `minDays=20`. Com `minDays=20` o lote de 01/01 do gingerbread passa a ser o
escolhido, o que confirma que a fronteira esta no lugar certo.

### O que a API devolve

`GET /api/basketodds/v1/lots/next?item=PART004`

```
lot:      7c6c1fec...  93 un.  vence 2027-01-04  (24 dias)
skipped:  dfed08d5...  320 un. vencido ha 11 dias
          79a7fc07...  30 un.  4 dias   - cedo demais
          aaa39af4...  30 un.  9 dias   - cedo demais
          efcbef4a...  30 un.  13 dias  - cedo demais
          d205327a...  70 un.  21 dias  - cedo demais (a fronteira)
otherUsableLots: 3
```

A resposta nao traz so o lote: traz tambem cada lote que foi pulado e por que. O Sam (ou o jurado)
confere com a tabela de estoque sem precisar confiar na gente.

Casos de borda testados:

| Chamada | Resposta |
|---|---|
| `item=part001` (minusculo) | 200, Candy Canes, pula o lote vazio |
| `item=PROD001` (uma cesta) | 200, `lot: null` e "e uma cesta pronta, peca uma das pecas, por exemplo PART004" |
| `item=NOPE` | 404 em JSON |
| sem `item` | 400 com exemplo de uso |
| `minDays=abc`, `asOf=2026-02-30` | 400 em JSON |
| sem senha | 401 |

### A conferencia

O instalador confere a API contra SQL para todos os 16 itens: quantos lotes usaveis, vencidos e
cedo demais, e se o lote escolhido e mesmo o usavel que vence primeiro. Total: 57 usaveis, 8
vencidos, 54 cedo demais. Bate com a analise em pandas do dia 1.

Teste negativo (a licao da etapa 2): trocamos `<=` por `<` na regra da fronteira, de proposito. A
conferencia falhou apontando exatamente os tres lotes do dia 21:

```
PART004 api 5/1/3 sql 4/1/4; PART004 chose d205327a..., not the earliest usable lot
PART007 api 5/1/2 sql 4/1/3; PART011 api 4/0/4 sql 3/0/5
```

Voltamos a regra certa e a conferencia passou de novo.

### Revisao da etapa 3 e do conjunto 1-3

- Conferencia contra SQL e pandas, com teste negativo. OK.
- Sem relogio real na regra; o "hoje" vem da configuracao ou do parametro `asOf`. OK.
- Erros sempre em JSON com codigo; erro inesperado vai para o log do IRIS sem expor detalhes. OK.
- API com senha (nada de acesso anonimo com `%All`, que vimos em concorrentes). OK.
- Instalador rodado de novo por cima: pula os dados, atualiza KPIs e web app, confere tudo. OK.
- Furo: a API nao sabe quanto de cada lote ja esta reservado para pedidos abertos. O dataset nao
  liga pedido a lote, entao nao ha como saber; vai escrito no README como limite.
- Ideia para a etapa 5: pedir uma quantidade (`qty=120`) e receber a lista de lotes a separar, na
  ordem, para cobrir o pedido. E o que o Sam faz na pratica.
- Furo: ainda sem especificacao OpenAPI da nossa API. Etapa 10.
- Herdado: tempo de espera documentado no README.

## 07/12/2026 (segunda, noite) - Etapa 4: umidade no armazem (tarefa 3)

### O pedido e o que falta nos dados

A tarefa 3 pede para avisar quando a umidade ameaca o estoque. O dataset nao tem nenhum sensor. Tem
o armazem (LOC-WARE-001, em Harrisburg, PA) e tem os produtos com categoria. Entao a umidade de
dentro precisa ser estimada a partir do tempo la fora, e isso tem que estar escrito em todo lugar:
toda issue sai com `"estimated": true`.

### O modelo, em uma frase

O ponto de orvalho de fora e o que entra pela porta: o ar umido entra, esquenta ate a temperatura
da zona e a umidade relativa cai. Quanto mais perto da doca, mais ar de fora (vento e chuva abrem
mais a porta). Tres zonas:

| Zona | Quanto ar de fora entra | O que guarda |
|---|---|---|
| Doca e expedicao | muito | Embalagem |
| Prateleiras do perimetro | medio | Biscoitos, snacks, doces |
| Prateleiras do centro | pouco | Chocolate, castanhas, bebidas |

A conta (formula de Magnus) e Python puro em `src/python/basketodds/humidity.py`, com 6 testes.
O IRIS chama o Python por dentro (Embedded Python), sem servico externo.

### Limites por categoria

Cada categoria tem um limite de atencao e um de acao. Os de biscoito, doce, chocolate e castanha vem
de fontes do setor (citadas na tabela `HumidityLimit`); snacks, bebidas e embalagem sao suposicao
nossa e estao marcados assim. A zona herda o limite da categoria mais sensivel que ela guarda naquele
momento: se o biscoito sai do perimetro, o limite do perimetro sobe sozinho.

### O tempo entra pelo Data Integration

O clima chega como arquivo CSV numa pasta de entrada e passa pelo caminho que o SCO propoe:
Business Service le o arquivo, uma transformacao (DTL) mapeia a linha, um processo (BPL) grava a hora,
e qualquer erro vai para o Event Log da production. Fonte: Open-Meteo (sem chave, CC BY 4.0). Por
padrao o app usa uma gravacao da previsao feita hoje, guardada no repositorio, para que a historia
seja a mesma sempre que alguem rodar. Com `weatherMode=live` ele busca a previsao do dia e, se a
internet falhar, volta para a gravacao e avisa.

A previsao gravada tem duas frentes de chuva na semana de 11/12: segunda 14/12 (30 mm, 99% la fora)
e quinta 17/12.

### O que sai: uma issue por periodo, escrita como registro de acao corretiva

Um "periodo" e uma sequencia de horas em que a zona fica acima do limite de atencao. Cada periodo
vira uma issue no SCO, pela API de dados do proprio SCO, com o que um registro de acao corretiva
precisa: leitura, limite, desvio, acao, responsavel e verificacao. Resultado para a semana de 11/12:

| Zona | Quando | Pico | Nivel | Acao sugerida |
|---|---|---|---|---|
| Perimetro | sex 11/12 madrugada | 60% | atencao | levar 50 lotes de biscoito e snack para o centro, que fica em 49% |
| Perimetro | seg 14/12 08h ate ter 10h | 83% | critico | desumidificador e portas da doca fechadas entre caminhoes |
| Centro | seg 14/12 | 73% | critico | idem (o centro tambem passa do limite das bebidas) |
| Doca | seg 14/12 e qui 17/12 | 96% | critico | levar as 4 caixas de embalagem para o centro |

A regra da acao: se o centro fica abaixo do limite durante o periodo, mover o estoque e o mais barato;
se nao fica, a saida e secar a zona. Quando o periodo ja comecou, a acao diz "agora", e nao "antes de"
uma hora que ja passou.

O registro completo fica na nossa tabela `HumiditySpell`, com o mesmo uid da issue
(`HUM-zona-aaaammddhh`). A issue do SCO guarda os numeros, porque o SCO limita a descricao a 128
caracteres e os dados da issue a 512. Descobrimos isso quando a API recusou a primeira issue.

Rodar de novo nao duplica nada: o uid e fixo por zona e hora de inicio. E uma issue que alguem ja
fechou continua fechada; a reexecucao so atualiza o texto.

### O KPI

`HumidityCriticalHours`: horas-zona acima do limite de acao nos proximos 7 dias, por zona, em cima de
um cubo novo (`BOZoneHumidity`). Menor e melhor: atencao a partir de 1 hora, alerta a partir de 6.
Hoje: 68 horas-zona.

### O que deu errado no caminho

- `hour` e `level` sao palavras reservadas do SQL do IRIS. As colunas viraram `readingHour` e
  `riskLevel`. Depois varremos todas as nossas propriedades contra a lista de reservadas do IRIS;
  so sobrou `time`, numa mensagem interna (ver a revisao).
- A categoria do produto se chama `productCategory`, nao `category`.
- O pipeline de clima mandava uma hora por vez e esperava a resposta: lento. Passou a enviar sem
  esperar, com 4 processos gravando em paralelo. A espera do instalador agora conta so as horas
  gravadas depois do inicio da carga, entao uma segunda execucao espera o arquivo novo de verdade.
- A carga do dataset do concurso usa o servidor Java do IRIS. Se ele ainda esta subindo, algumas
  tabelas carregam 0 linhas e so aparece uma mensagem, sem erro. A conferencia de contagens da
  etapa 1 pegou (Supplier, Customer e Location com 0). Agora o instalador sobe o servidor Java antes
  da carga e falha se ele nao subir.

### A conferencia

O instalador confere, contra SQL:

- uma estimativa por zona para cada hora de clima (768 horas x 3 zonas = 2304);
- horas criticas por zona no cubo = horas criticas no SQL, com o limite de cada zona calculado de novo
  a partir do estoque que ela guarda;
- um periodo, uma issue no SCO.

Dois testes negativos:

1. Apagamos uma issue pela API do SCO. A conferencia falhou com "9 spells but 8 SCO issues". Rodando a
   avaliacao de novo, a issue voltou e a conferencia passou.
2. Mudamos uma hora do centro para 99% direto na tabela, sem refazer o cubo. A conferencia falhou com
   "CORE critical hours cube 12 sql 13". Refeita a estimativa, passou.

Build do zero com as etapas 1 a 4: todas as 17 tabelas carregadas, clima pelo pipeline, todas as
conferencias passaram (`CHECK: OK`).

### Revisao da etapa 4 e do conjunto 1-4

- Tudo que e estimado diz que e estimado, e os limites que sao suposicao nossa estao marcados. OK.
- Issues criadas pela API do SCO, nunca direto na tabela; idempotentes; nao reabrem issue fechada. OK.
- Funciona sem internet (gravacao no repositorio) e com internet (modo live, com volta automatica). OK.
- Instalador inteiro rodado de novo por cima: dados pulados, clima recarregado, tudo conferido. OK.
- Furo: o cubo de umidade so e refeito pelo instalador. Quando o clima for atualizado no dia a dia,
  precisa de uma tarefa agendada que recarregue o clima, refaca a estimativa e o cubo. Etapa 5.
- Furo: a mensagem do pipeline tem um campo chamado `time` (tambem reservado). Nao atrapalha, porque
  ninguem consulta essa tabela por SQL, mas fica anotado.
- Furo: o modelo de zonas nao foi calibrado com sensor real (nao ha sensor no dataset). Os parametros
  estao numa tabela e podem ser ajustados sem mexer no codigo.

## 07/12/2026 (segunda, noite) - Etapa 5: o motor de chances

### A pergunta

O Sam quer saber, na segunda de manha, o que vai sair no prazo e o que ele faz hoje para salvar o resto.
Antes de escrever o motor, olhamos os dados com essa pergunta na cabeca, e eles mudaram o desenho:

- Os 504 pedidos de loja abertos precisam de pouca peca. Faltam bengalinhas, biscoito de gengibre e
  Papai Noel de chocolate no estoque de hoje, mas as remessas a caminho chegam antes das datas.
- O historico dos pedidos de loja mostra 73% saindo no prazo, e o atraso nao tem relacao com estoque:
  e a variacao normal da expedicao.
- O risco de peca de verdade esta na demanda que ainda vai chegar. O plano de demanda do dataset tem
  cerca de 11 mil cestas ate 27/01. So de Papai Noel de chocolate seriam quase 20 mil unidades.

Entao o motor responde duas coisas: a chance de cada pedido aceito sair no prazo, e quanto do plano de
demanda as pecas em estoque e a caminho conseguem cobrir, semana a semana.

### Como o motor funciona

Monte Carlo: 500 futuros possiveis. Em cada um:

1. Cada remessa a caminho chega no ETA mais um atraso sorteado do historico daquele fornecedor. Cada
   compra ainda nao despachada chega na data pedida mais um atraso sorteado do mesmo jeito. Uma remessa
   que ja esta atrasada so sorteia atrasos maiores que o atraso que ela ja tem.
2. Dia a dia, os pedidos aceitos pegam pecas primeiro, pela data comprometida mais cedo (EDD). Uma cesta
   so sai inteira (kit completo). Lote sai por FEFO e so conta se ainda tiver 21 dias de validade na data
   do pedido (a mesma regra da tarefa 2).
3. Depois vem o plano de demanda: cada semana do plano menos o que as lojas ja pediram para aquela
   semana, espalhado pelos dias. Pode ser atendido em parte. E nunca pega peca que um pedido aceito
   ainda espera.
4. A expedicao sorteia o atraso normal do historico.

Resultado: chance por pedido, cestas do plano no prazo, atrasadas e sem peca, qual peca trava, e qual
fornecedor causa cada atraso. Tudo com semente fixa: o mesmo dado da o mesmo numero em qualquer maquina.

As regras com nome (EDD, FCFS, FEFO, kit completo, validade minima na expedicao) estao no topo do
codigo do motor, cada uma com o motivo.

### O que saiu (semana de 11/12)

- 504 pedidos abertos, 82 ja vencidos antes de 11/12. Dos outros, cerca de 309 saem no prazo, quase
  todos os que atrasam por causa da expedicao, nao de peca.
- Plano de demanda: 9.425 cestas ainda nao pedidas ate 31/01. Cerca de 4.800 saem no prazo e cerca de
  3.200 nao tem peca ate 31/01. A peca que trava e o Papai Noel de chocolate (PART008): a partir de 22/12
  a cesta Chocolate Deluxe e a bandeja Office Party param de fechar.
- O fornecedor que mais atrasa cestas e a SUP-0004 (cerca de 690 cestas). A acao com maior efeito medido
  e cobrar dela a compra de 470 Papai Noel: cerca de 81 cestas a mais no prazo.

### Cobrar fornecedor, com efeito medido

Para cada remessa que mais causa atraso, o motor roda os mesmos futuros de novo com a remessa chegando
no maximo na data planejada (adiantada continua adiantada). Mesma semente, entao a diferenca e a acao e
nao a sorte.

Duas surpresas honestas:

- A primeira versao fixava a chegada na data planejada, o que tirava tambem a chance de chegar adiantada.
  Um teste pegou: a acao parecia piorar. Agora e "no maximo nesta data".
- Algumas cobrancas ainda dao ganho levemente negativo. Nao e erro: um lote que chega antes tambem vence
  antes, e com a regra dos 21 dias ele pode deixar de servir para as semanas seguintes. A tela vai mostrar
  so as que ajudam, e dizer por que as outras nao entram.

### A conferencia

O motor roda em Python puro (testado fora do IRIS com 21 testes) e le os dados do SCO por SQL. Duas
conferencias:

1. Montamos o mesmo retrato dos dados direto dos CSVs do concurso, com pandas, sem o codigo do app. O
   retrato do IRIS e o do pandas sao identicos, e a simulacao com a mesma semente da exatamente o mesmo
   resultado. Na primeira tentativa nao bateu, e o erro estava no nosso pandas: para descontar o que ja
   chegou das compras, ele usava a expedicao de vendas. O app estava certo.
2. No instalador, uma conferencia recalcula por SQL, sem o codigo do motor: pedidos abertos com saldo,
   cestas por pedido, pedidos ja vencidos e o plano liquido por produto e semana. Confere tambem que
   chance fica entre 0 e 1, e que cada cesta do plano conta uma vez so (no prazo + atrasada + sem peca =
   planejada).

Teste negativo: tiramos de proposito o `%EXACT` que corrigiu um bug real no caminho (o IRIS agrupa texto
em maiusculas e os ids sao minusculos, entao as quantidades ja expedidas nao eram descontadas). A
conferencia falhou em tres pontos: "orders engine 520/1033/93 sql 504/916/82", 86 pedidos com cestas
diferentes, e o plano de varias semanas. Voltamos o `%EXACT` e passou.

### O que deu errado no caminho

- A validade de uma remessa nova: primeiro usamos a mediana dos lotes em estoque, que ja estao velhos
  (14 dias para biscoito). Com a regra dos 21 dias, nada que chegasse serviria. Agora vale a validade do
  lote mais fresco da peca (40 a 50 dias), que e a melhor estimativa da validade no recebimento.
- O plano de demanda pegava peca que um pedido aceito, travado em outra peca, ia precisar depois. Agora o
  plano nunca mexe no que um pedido aceito espera, e um teste garante isso.
- Desempenho: para cortar tempo, pulamos pecas sem saldo. A primeira versao pulava cedo demais (peca sem
  saldo para uma cesta de 3 unidades ainda servia para uma de 1). O total mudou um pouquinho, e isso
  denunciou. Corrigido e com teste.
- Um `GROUP BY orderStatus` em `SC_Data.SalesOrder` derruba o compilador de SQL (`<FRAMESTACK>`). A mesma
  consulta funciona em `PurchaseOrder`. Anotado para investigar e reportar.

### Revisao da etapa 5 (parte 1) e do conjunto 1-5

- Motor testado fora do IRIS, resultado identico ao de uma conta independente, conferencia com teste
  negativo no instalador. OK.
- Regras declaradas e parametros num lugar so (data, horizonte, rodadas, semente). OK.
- Pedidos aceitos protegidos: o plano nunca pega a peca deles. OK.
- Furo: ainda falta o simulador de meta ligado ao app (o calculo existe e esta testado), o backtest com
  calibracao e a saude dos dados. Proximas partes da etapa 5.
- Furo: o motor leva cerca de 40 s no instalador. Aceitavel no build; para a tela vai rodar por agenda e
  a tela le o ultimo resultado.
- Furo: a variacao normal da expedicao (27% de atraso no historico) pesa mais que peca nos pedidos aceitos.
  O app nao tem como mexer nela; vai aparecer separada na tela, para o Sam nao cobrar fornecedor por um
  atraso que e da expedicao.

## 07/12/2026 (segunda, noite) - Etapa 5, parte 2: o simulador de meta

### O pedido

"Quero N cestas de tal tipo ate tal dia: consigo? com que chance? se nao, o que pedir de quem e ate
quando?" Agora isso e uma chamada da API:

```
GET /api/basketodds/v1/goal?product=PROD003&baskets=1500&by=2026-12-23
```

A meta entra depois dos pedidos ja aceitos: ela nunca tira peca prometida a uma loja.

### O que a resposta traz

| Campo | Exemplo (1.500 Chocolate Deluxe ate 23/12) |
|---|---|
| verdict, chance | "no", 0% |
| mostWith90 | 975 cestas com 90% de chance ate 23/12 |
| earliestDayFor90 | 04/01 para as 1.500 |
| bottleneck | PART008, Papai Noel de chocolate |
| por peca | falta tipica 1.394, pessimista 1.574 |
| coming | o que cada fornecedor ja tem a caminho dessa peca e quanto deve chegar ate 23/12 |
| orderMore | pedir mais a SUP-0001 ou SUP-0002 ate 16/12 (prazo pessimista de 7 dias no historico) |

O "ate quando pedir" e planejamento reverso: a data da meta menos o prazo P90 do fornecedor, medido do
pedido feito ate a entrega no historico. P90 e nao a media, porque quem pede pela media chega atrasado
metade das vezes.

### O que deu errado no caminho

- A primeira versao achava o "dia mais cedo" com busca binaria, supondo que quanto mais tarde, mais
  cestas. Errado: o estoque vence. Em 31/01 a regra dos 21 dias ja descarta lotes que em 04/01 ainda
  serviam, entao a busca dizia "nunca" quando a resposta certa era "04/01". A versao nova olha todos os
  dias em cada futuro, numa passada so. Ficou certa e 3 vezes mais rapida (8 s em vez de 27 s).
- Entradas erradas respondem em JSON com o motivo: produto que nao e cesta (404), quantidade fora de 1 a
  20.000, data fora do periodo ou invalida (400), sem senha (401).

### Revisao

- Testado fora do IRIS (23 testes no total) e pela API com os dados do concurso. OK.
- Furo: a meta nao disputa peca com o plano de demanda, so com os pedidos aceitos. Isso e de proposito (a
  meta e o plano que o Sam esta testando), mas a tela precisa dizer isso.
- Furo: 8 s por pergunta. Aceitavel com um aviso de "calculando" na tela.

## 07/12/2026 (segunda, noite) - Etapa 5, parte 3: perda por validade

### A pergunta

"Tem cesta com item vencido?" Cesta montada nao existe no estoque, so as pecas. Mas todas as 8 cestas usam
alguma peca que tem lote vencido parado no armazem, e o problema maior nem e esse.

### O que o dado mostra em 11/12

| | Lotes | Unidades | Valor |
|---|---|---|---|
| Vencidos | 8 | 5.091 | US$ 24.601 |
| Vencem ate 01/01 (nao podem ir para loja pela regra dos 21 dias) | 54 | 64.569 | US$ 344.561 |

So 15% da barra de granola e cerca de um terco dos biscoitos, castanhas e kits de casa de gengibre
ainda podem ir para loja. O valor vem do custo medio pago nas compras de cada peca.

### A perda projetada

O motor ja simulava o estoque dia a dia, entao agora ele tambem conta o que sobra e vence sem uso ate
31/01, depois que os pedidos aceitos e o plano de demanda pegaram o que podiam: cerca de US$ 885 mil.

Parece muito, e a conta e simples de conferir: biscoito amanteigado tem 28 mil unidades em estoque e mais
11 mil chegando, para uma necessidade de 14 mil ate o fim de janeiro, com lotes que duram menos de 40
dias. E o Papai Noel de chocolate, que trava as cestas Chocolate Deluxe e Office Party, deixa parados os
outros itens dessas cestas.

Separamos duas coisas que pareciam iguais: estoque vencido ate 31/01 (perda) e estoque ainda na validade
em 31/01 mas com menos de 21 dias (nao e perda, so o corte da temporada). Na primeira versao estavam
juntos e davam US$ 1,08 milhao.

### O que fazer, por lote e por compra

A API `GET /api/basketodds/v1/shelf` devolve tres listas:

1. Descartar agora: os 8 lotes vencidos, com valor. Eles ainda contam como estoque no SCO e inflam o que
   parece disponivel.
2. Usar antes de vencer: os 54 lotes que nao podem ir para loja, com a data limite e a sugestao (uso
   interno, venda direta ou doacao).
3. Revisar compras: cada linha de compra ainda nao despachada que, na simulacao, vence quase toda sem uso.
   Sao 36 linhas, cerca de US$ 69 mil. Exemplo: kits de casa de gengibre (PART005) de seis fornecedores,
   cerca de 380 de cada 390 unidades venceriam paradas. Para isso o motor passou a marcar cada lote que
   chega com a compra de origem.

### A conferencia

No instalador, por SQL e sem o codigo do motor: lotes e unidades vencidos e abaixo de 21 dias por peca,
unidades utilizaveis e custo unitario. E duas regras: o que ja venceu sempre entra na perda projetada, e
nenhuma compra perde mais unidades do que tem.

Teste negativo: trocamos `<=` por `<` na fronteira dos 21 dias. A conferencia falhou apontando exatamente
os tres lotes que vencem no dia 21 (PART004, PART007, PART011), os mesmos da fronteira da tarefa 2.

### Revisao

- Mesmo criterio de vencido e de 21 dias da API do lote. OK.
- Valor em dolar com o custo medio de compra; o dataset nao tem custo por lote. Dito na resposta da API.
- Furo: o motor nao sabe de demanda depois de 31/01, entao "vence sem uso" vale para a temporada.
- Proximo: um KPI de "% do estoque vencendo" para o dashboard da tarefa 4.

## Etapa 5, parte 4: plano de compra que nao deixa vencer

Medir a perda nao basta: a pergunta seguinte e "quanto eu compro, de quem e ate quando, sem comprar o que
vai vencer parado?". Isso e um extra em cima do que ja existia: as chances dos pedidos, o plano de demanda
e a perda por validade saem identicos (308,9 pedidos no prazo, 4.817,2 cestas do plano, US$ 885.010 de
perda projetada), so que agora com um plano de compra ao lado.

### Como calcula

E o calculo de necessidade liquida do MRP, com validade:

1. A demanda de cada peca por dia vem das cestas, pela receita (BOM): pedidos aceitos primeiro (pedido ja
   atrasado vence hoje), depois o plano de demanda menos os pedidos ja feitos.
2. Em cada futuro simulado (atrasos dos fornecedores sorteados do historico, como no motor), cada peca e
   confrontada com o estoque e com o que esta chegando, dia a dia. Um lote so conta se ja chegou e ainda
   tem 21 dias de validade depois do dia de entrega. O que faltar e necessidade daquele dia.
3. Nos futuros, a necessidade acumulada por dia e lida em 90% e em 50%. Essa curva e "quanto precisa ter
   chegado ate cada dia".
4. A curva vira compras que nao vencem: uma entrega dura o mesmo que o lote mais novo da peca, entao uma
   compra que chega no dia A so atende entregas ate A + validade - 21 dias. A necessidade seguinte e
   outra compra, nao uma compra maior.
5. Fornecedor e dia do pedido: programacao para tras com o prazo de entrega de 90% do historico de cada
   fornecedor para aquela peca. Entre os que ainda dao tempo, o que pode ser pedido por ultimo.
6. Linhas de compra abertas que, em 9 de 10 futuros, deixam pelo menos N unidades vencerem sem uso:
   reduzir a linha em N.
7. Prova: compras e reducoes voltam para o motor completo (kit completo, pedidos aceitos primeiro, compra
   nova com prazo sorteado do historico do fornecedor), com os mesmos futuros de antes.

### O resultado (posicao de 11/12)

- 6 compras, cerca de US$ 78,5 mil, em tres pecas (PART008, PART004, PART003). A primeira e para hoje:
  5.367 unidades de PART008 do SUP-0001, para chegar ate 18/12. 58 unidades eram para antes e saem
  atrasadas, e o plano diz isso.
- Cestas no prazo: de 5.443 para 9.381 com as compras. Nenhuma unidade comprada vence sem uso.
- 25 linhas para reduzir, cerca de US$ 48,7 mil, sem tirar nenhuma cesta do prazo (5.443 antes e depois).
- Perda por validade: de US$ 884,5 mil para US$ 812,2 mil. Parte do ganho vem de um efeito que so a
  simulacao completa mostra: com a peca gargalo comprada, as outras pecas da cesta deixam de ficar paradas
  esperando e param de vencer.
- O que sobra de perda e estoque que ja existe e nao tem demanda na temporada. Compra nao resolve; e a
  lista "usar antes de vencer" da parte 3.

A API `GET /api/basketodds/v1/buy` devolve as regras, a prova (agora, com compras, com reducoes, com as
duas), a lista de compras com a acao em texto e a lista de reducoes. Com `?item=PART008` traz tambem a
curva dia a dia: quanto vence de demanda e quanto ainda precisa chegar ate aquele dia.

### A conferencia

No instalador, por SQL e sem o codigo do motor: a demanda de cada peca em cada dia refeita da receita,
dos pedidos e do plano (832 pares peca-dia); a curva nunca desce; as compras somam a necessidade de 90%;
nenhuma compra dura mais que a validade permite; o dia do pedido e a chegada menos o prazo; cada reducao
bate com a quantidade aberta da linha no SCO; e as reducoes nao tiram cesta do prazo.

Teste negativo: somamos 1 unidade na demanda de PART008 em 12/12 e 1 unidade no corte de duas linhas. A
conferencia apontou as tres. Desfeito, voltou a passar.

### Revisao

- Pressuposto: o fornecedor aceita a quantidade pedida (o dataset nao tem capacidade de fornecedor).
  Registrado nas regras da API.
- O desempate entre fornecedores com o mesmo prazo vai para quem tem mais historico de entrega da peca.
- A rodada do motor passou de cerca de 40 s para cerca de 65 s, por causa de tres simulacoes de prova.
- Furo: preco por fornecedor nao entra; o valor usa o custo medio da peca, como na parte 3.

## Etapa 5, parte 5: KPI de validade, backtest e saude dos dados

### KPI "estoque que nao pode ir para loja"

Quarto KPI no SCO, ao lado dos de fornecedor e de umidade: a parcela das unidades em estoque que ja venceu
ou tem 21 dias ou menos de validade. Cubo proprio (BOShelfLife) sobre o estoque do SCO, medida em unidades
(nao em lotes) e tipo percentual. Valor em 11/12: 57% (69.660 de 122.783 unidades), calculado pelo proprio
SCO. Faixa amarela a partir de 10%, vermelha a partir de 20%, entao ele abre vermelho, e deve abrir.

Conferencia: unidades por item e por situacao, cubo contra SQL com a regra dos 21 dias escrita no SQL.
Teste negativo: com 20 dias no SQL, a conferencia apontou PART004, PART007 e PART011, os mesmos lotes da
fronteira das partes anteriores.

### Backtest: as chances acertam?

Pergunta testada: "esta remessa, ainda a caminho, chega ate o ETA?". Origem movel: em cada dia de 25/11 a
10/12 o motor so conhecia as entregas ja feitas ate aquele dia, deu a chance de cada remessa em transito com
o mesmo codigo da simulacao, e a chegada real respondeu.

- 3.092 perguntas, 1.386 remessas, 16 dias de corte. 58,5% chegaram ate o ETA.
- Brier do motor 0,207 contra 0,269 de dar a todos a taxa historica: 23% melhor.
- Confiabilidade: nas faixas de 20% a 90% a chance dada e o que aconteceu ficam a poucos pontos (ex.: 54%
  dado, 54% aconteceu). Na faixa de 90% a 100% o motor e otimista: deu 96%, aconteceram 77%. Fica dito na
  API, nao escondido.
- A mesma remessa e perguntada em varios dias, entao as perguntas nao sao independentes. Tambem dito.

Conferencia: por SQL, corte a corte, quantas remessas estavam em transito com ETA no periodo e quantas
chegaram ate o ETA. Bate: 3.092 e 1.810.

Teste negativo que ensinou algo: incluir o proprio dia do corte no ETA fez o ganho subir de 23% para 45%. E
ganho falso: pergunta sobre remessas que ja se sabe que atrasaram. A conferencia pegou a diferenca.

O campo de previsao de chegada do proprio SCO esta vazio nos dados, entao nao ha previsao do SCO para
comparar.

### Saude dos dados

Doze regras sobre as tabelas que o motor le, cada uma com quantas linhas olha, quantas quebram e o que o app
faz com elas. Nota por tabela: parcela das linhas que nao quebram nenhuma regra.

- Estoque 92,5: 8 lotes vencidos ainda contados como estoque, 1 lote zerado.
- Linhas de compra 98,4: 48 linhas de pedidos abertos ja recebidas por inteiro (status desatualizado).
- Remessas 97,3: 48 em transito com ETA ja passado (o motor so sorteia atrasos que ainda podem acontecer).
- Pedidos de venda 99,6: 16 abertos sem nada a entregar.
- Sem nenhum registro orfao, nenhuma entrega acima do pedido, nenhum produto sem receita.

Conferencia: os numeros do painel batem com o que o motor fez. Pedidos abertos 520 menos 16 desatualizados =
504 pedidos nas chances; 8 lotes vencidos no painel = 8 na perda por validade. Teste negativo: somando 1 nas
duas regras, a conferencia apontou as duas.

APIs novas: `GET /backtest` e `GET /health`.

### Revisao da etapa 5 inteira

- Tudo o que o motor responde tem conferencia independente no instalador: chances (pedidos, plano),
  perda por validade, plano de compra, KPI de validade, backtest e saude dos dados. Cada uma com teste
  negativo registrado aqui.
- Nenhum numero novo mudou um numero antigo: 308,9 pedidos no prazo, 4.817,2 cestas do plano, US$ 885.010
  de perda projetada continuam os mesmos.
- Furos conhecidos: o backtest cobre o atraso de fornecedor (a maior incerteza), nao o pedido inteiro, porque
  o estoque de 01/12 nao pode ser reconstruido lote a lote com os dados. Capacidade e preco por fornecedor
  nao existem nos dados.

## Etapa 6, parte 1: acoes aprovadas, acompanhamento no SCO e auditoria

O app sugere; uma pessoa decide. Cada decisao vira uma acao acompanhada ate o SCO mostrar que foi feita, com
uma issue no SCO e uma trilha de auditoria.

### Os tipos de acao e o caminho de cada um

- Comprar (do plano de compra): aprovada, pedida (uma linha de pedido de compra no SCO casa com ela),
  chegou (a linha foi recebida por inteiro).
- Reduzir uma linha de compra: aprovada, feita (a linha no SCO tem no maximo as unidades a manter).
- Pedir antecipacao ao fornecedor: aprovada, feita (a entrega chegou; a nota diz se chegou no dia pedido).
- Descartar lote vencido: aprovada, feita (o lote saiu do estoque no SCO).
- Umidade: a pessoa fecha a issue do SCO com o resultado da verificacao (estilo HACCP: leitura, limite,
  acao, responsavel, verificacao).
- Qualquer uma pode ser rejeitada (com motivo obrigatorio) ou cancelada antes de acontecer.

### Nao comprar duas vezes

A pergunta do usuario era: como nao comprar a mesma coisa duas vezes? Entre "aprovado aqui" e "pedido no
SCO" ha dias em que alguem pode pedir de novo. Entao:

- compra aprovada conta como entrega a caminho nas rodadas seguintes: pedida no dia limite (ou hoje, se ja
  passou), chegando depois de um prazo sorteado do historico do fornecedor para a peca;
- quando aparece no SCO uma linha de pedido do mesmo fornecedor e peca, criada depois da aprovacao (o SCO
  preenche sozinho a hora de criacao do registro), a acao passa a "pedida" e a aprovacao para de contar: a
  linha do SCO e que conta, nunca as duas;
- reducao aprovada: a linha conta so as unidades a manter, ate o SCO mostrar a linha reduzida;
- antecipacao e descarte nao mudam a simulacao ate o SCO mostrar: sao pedidos, nao fatos.

### Issue no SCO e auditoria

- Aprovar abre uma issue no SCO com o mesmo codigo da acao (ex.: BO-BUY-00008), com o que fazer, ate quando
  e o efeito medido. Quando o SCO mostra a acao feita, a issue fecha com o resultado na nota, tipo de
  resolucao manual e quem aprovou. Cancelar fecha como "nao e mais valida".
- Trilha de auditoria: cada mudanca de status e uma linha com quem, quando (relogio e data de negocio), de
  qual status para qual, e a nota. Uma linha gravada nao muda: o objeto recusa salvar de novo e um gatilho
  SQL recusa UPDATE.
- Aprovar exige o recurso BasketOdds_Approve (papel BasketOddsApprover). Ler nao exige.

API: `GET /actions` (sugestoes da rodada mais nova e acoes decididas), `POST /actions` (decidir),
`GET /actions/{uid}` (com historico), `POST /actions/{uid}/cancel`.

### A conferencia

No instalador, de ponta a ponta, dentro de uma transacao desfeita no fim (nada fica no app nem no SCO):
aprova a primeira compra sugerida; confere acao, auditoria e issue aberta; pergunta de novo ao plano de
compra; cria um pedido de compra no SCO; confere "pedida"; cria a entrega; confere "chegou", issue fechada
e tres linhas de auditoria; tenta aprovar sugestao inexistente (404) e alterar auditoria (recusado).

Resultado: PART008, 5.367 unidades aprovadas; o plano sugeria 10.653 unidades de PART008 antes e 5.286
depois, exatamente 5.367 a menos.

Teste negativo: com a compra aprovada desligada no motor, o plano continuou sugerindo 10.653 e a conferencia
acusou a compra em dobro.

### O que deu errado no caminho

- `at` e palavra reservada no SQL do IRIS: os eventos gravavam, mas toda consulta falhava. Virou `eventAt`, e
  agora todas as 478 propriedades das nossas classes sao varridas contra a lista de reservadas. Sobrou so
  `time` numa mensagem de interoperabilidade que nao e consultada por SQL.
- O IRIS devolve datas `%Date` ao Python como numero de dias. A leitura de datas agora aceita os dois
  formatos, com teste.
- Fechar issue no SCO: a atualizacao recusa o campo ID que a consulta devolve, e a hora de fechamento tem de
  vir em ISO com "T" e "Z". O fechamento agora manda so os campos de fechamento.

### Revisao

- Pressuposto: o pedido de compra que casa com a aprovacao e o do mesmo fornecedor e peca, criado depois
  dela, com a quantidade mais proxima. Um pedido parcial casa e a acao segue ate a linha ser recebida.
- Falta testar a recusa (403) com um usuario sem o recurso de aprovacao: vai para os testes da etapa 9.
- Proximo: metas salvas ("preciso de N cestas no dia X") com alerta diario quando a chance cair abaixo de 90%.

## Etapa 6, parte 2: metas salvas com alerta diario

Ideia do usuario: "informar quantas cestas preciso em determinado dia e ter o alerta diario". O simulador de
meta ja respondia na hora; agora a meta fica salva e e conferida todo dia.

- Meta: produto, quantidade, data. Ao salvar, ja roda o simulador e guarda a chance, o maximo com 90% e a
  primeira coisa a fazer.
- Todo dia (tarefa do IRIS as 06:00, "Basket Odds daily"): segue as acoes aprovadas no SCO, roda as chances e
  o plano de compra, a saude dos dados e todas as metas. Cada conferencia de meta fica no historico, entao da
  para ver a chance subir ou cair.
- Abaixo de 90%: a meta fica "em risco" e abre (ou atualiza) uma issue no SCO com o mesmo codigo da meta,
  dizendo o que fazer. Exemplo: 1.500 cestas de PROD003 ate 23/12, 0% de chance, "pedir cerca de 1.574
  PART008 do SUP-0001 ate 16/12". Voltando a 90% ou mais, a issue fecha com "de volta ao rumo". Cancelar a
  meta ou passar da data fecha a issue como "nao e mais valida".
- Salvar ou cancelar meta exige o mesmo recurso de aprovar acoes.

API: `GET /goals`, `POST /goals`, `GET /goals/{uid}` (com historico), `POST /goals/{uid}/cancel`.

Conferencia (transacao desfeita no fim): a meta impossivel fica em risco com a mesma chance que o simulador
da sozinho e issue aberta; a meta de 1 cesta fica no rumo e sem issue; cancelar fecha a issue; uma linha de
historico por conferencia. Teste negativo: com o limite de 90% trocado por 0, a meta impossivel passou como
"no rumo" e a conferencia acusou as tres diferencas. A tarefa diaria rodou de verdade em 54 s, com os mesmos
numeros de sempre.

Pressupostos (anotados para o usuario confirmar): a meta disputa as pecas so com os pedidos aceitos, como no
simulador (o plano de demanda fica de fora, porque a meta e o plano que se quer testar); a tarefa diaria roda
com o usuario administrador do container.

## Etapa 6, parte 3: um vazio que virava texto

Ao montar os dados do prototipo, a peca que trava cada pedido aparecia como "18@%SYS.Python"
em vez de vazio. Causa: quando o motor em Python passa None como parametro para o SQL do
IRIS, o valor gravado e uma referencia ao objeto Python, nao NULL. Afetava 501 dos 504
pedidos e 15 das 38 semanas do plano. Nenhum numero mudava, so o campo que diz a causa.

Correcao: o motor troca cada parametro None por NULL no proprio texto do SQL antes de gravar
(teste em Python cobre o caso). A conferencia da rodada ganhou uma regra nova: a peca citada
como causa precisa existir em alguma receita ou ficar vazia. Teste negativo: a regra nova
reprova a rodada antiga ("501 orders and 15 plan weeks name a cause that is not a part") e
aprova a rodada nova. Os numeros conferidos continuam iguais: 308.9 pedidos no prazo,
4817.2 cestas do plano, $885,010 de perda projetada.

## Etapa 7, prototipo, e etapa 9, parte 1: a API so aceita escrita vinda do app

Prototipo clicavel feito com os numeros reais (seis telas: Today, Orders, Purchases, Shelf life,
Goals, Trust), em revisao antes de virar codigo. Montar o prototipo foi o que achou o vazio gravado
como texto da parte anterior.

Na API, toda resposta agora leva os cabecalhos de seguranca (nosniff, Content-Security-Policy sem
nenhuma fonte, frame-ancestors none, sem referrer, sem cache). Toda rota que grava exige corpo JSON
(um formulario HTML de outro site nao consegue mandar) e recusa pedido de outra origem.
Conferido com curl: formulario comum 415, Origin de outro site 403, Sec-Fetch-Site cross-site 403,
mesma origem e script sem Origin passam para a validacao normal (400 com o motivo).

## Etapa 9, parte 2: sem senha padrao, dois usuarios de demo, rota que falha nao responde vazio

O build agora exige um arquivo .env (copiado de .env.example) com duas senhas: uma para SuperUser,
_SYSTEM e Admin, outra para os usuarios de demo. Sem elas, ou com os valores do exemplo, o build para
com a mensagem do que fazer. A senha SYS de fabrica nao sobrevive ao build.

Usuarios de demo: sam (planejador, aprova acoes e salva metas) e viewer (so le). O papel de leitura
tem o banco de dados do SCO e permissao SQL de leitura em SC_Data; grava so no esquema do app.
Conferido por curl com os dois: todas as rotas de leitura 200; viewer recebe 403 ao aprovar e ao
salvar meta; sam aprova (abre a issue no SCO) e salva meta (201); sem senha ou senha errada, 401.

Teste com o usuario de leitura achou um problema: a rota de saude dos dados respondia 500 com
variavel indefinida, porque a consulta sem permissao voltava vazia em silencio. Pior seria uma rota
responder lista vazia como se nao houvesse nada. Toda consulta dinamica da API passa agora por um
ajudante que transforma erro de SQL em erro da rota. Teste negativo: tirando a permissao de leitura
do esquema do app, health, goals, actions e shelf passam a responder 500 com a causa no log do IRIS;
devolvendo a permissao, 200 de novo.

## Etapa 9, parte 3: healthcheck pela API e smoke test para o jurado

Nova rota GET /status: responde pronto so quando existe uma rodada da simulacao e uma checagem de
saude dos dados; senao 503 dizendo o que falta. O healthcheck do container chama essa rota com o
usuario de leitura. Assim o container so fica "healthy" quando a nossa API responde de verdade, nao
quando o processo apenas esta de pe.

scripts/smoke.sh: o jurado roda depois de subir e recebe OK ou o item que falhou. Espera o app ficar
pronto, le todas as rotas, confere as recusas (sem senha, senha errada, senha SYS de fabrica, viewer
aprovando ou salvando meta, formulario comum, outra origem, entrada ruim, acao que nao existe) e os
cabecalhos de seguranca. Nao grava nada: toda checagem de escrita e uma recusa. 21 itens, OK.
Testes negativos: com a senha errada no .env ele falha na hora e diz para refazer o build; sem nada
na porta ele fica esperando e desiste depois de 5 minutos.

Tropeco: o script saiu com fim de linha do Windows e o shell nao leu. O repositorio ja normaliza
para LF no git; o arquivo local foi corrigido.

## Etapa 9, parte 4: o container fica healthy so com a API respondendo, e %UnitTest

Build do zero com o healthcheck novo: o container chega a "healthy" e o smoke test da OK. Teste
negativo do healthcheck: o mesmo comando com a senha errada termina com erro (401), entao o container
nao se diria saudavel com a API recusando.

As conferencias que o instalador roda agora tambem rodam pelo gerenciador de testes do IRIS
(%UnitTest), a qualquer momento: scripts/unit-tests.sh, uma linha por teste. Nove testes: KPIs,
lotes, umidade, simulacao e plano de compras, backtest, saude dos dados, acoes, metas, e um que
garante que uma consulta com erro gera erro em vez de lista vazia. Os que gravam desfazem a propria
transacao. Teste negativo: somar 100 unidades a uma compra sugerida faz o teste da simulacao falhar
(8 de 9 passam); desfeito, os 9 passam. Junto com os 40 testes do motor em Python.

## Etapa 9, parte 5: pacote IPM

O caminho principal continua o Docker. O IPM e um segundo caminho, para quem ja tem um SCO rodando:
module.xml carrega as classes no namespace SC, copia o motor Python, os scripts e o retrato do
clima, e chama BasketOdds.Setup.Installer.Package. Esse metodo baixa a base do concurso no mesmo
commit fixo do Docker, confere cada arquivo pelo SHA256SUMS, aponta os caminhos para a pasta do
pacote e roda os mesmos passos e conferencias do build. Passo a passo em docs/IPM.md.

Decisao: pela instalacao do pacote a instancia mantem as proprias senhas. Trocar a senha do
SuperUser de um servidor que ja existe nao e papel de um pacote. So os papeis do app sao criados;
os usuarios de demonstracao sam e viewer so quando BO_DEMO_PASSWORD existe no ambiente.

Conferido num SCO Community limpo, sem nada do app: IPM instalado em %SYS e mapeado para SC (o IPM
nao instala direto em SC nessa imagem, bug 33 do repositorio de bugs do SCO), depois zpm "load".
Todas as fases com SUCCESS, CHECK: OK em cerca de 3 minutos, /status responde pronto, /shelf 200 e
sem senha 401. Teste negativo: com um checksum adulterado a instalacao para com "Dataset download or
checksum failed" antes de mexer na configuracao, e o app que ja estava instalado continua respondendo.

Dois tropecos. Um postcondicional com espacos nao compilava (o build do Docker tambem pegou). E o
IPM terminava com erro *NoTransaction depois do SUCCESS: ele roda a instalacao dentro de uma
transacao, e nossas conferencias que desfazem o que gravam usavam TROLLBACK sem nivel, que desfaz a
transacao de fora tambem. Passaram a usar TROLLBACK 1. Medindo o nivel depois de cada passo, todos o
mantem; o LOAD DATA da carga da base confirma o que grava aos poucos e encerra a transacao do IPM, por
isso o Package devolve o nivel que recebeu. Depois disso, nenhum erro do inicio ao fim.

Build do zero do Docker com as mudancas: CHECK: OK.

## Etapa 9, parte 6: views para Power BI

O bonus de BI pede um relatorio externo ligado aos dados do SCO. O lado do app ficou pronto: seis
views SQL no esquema BasketOdds_BI (pedidos com chance e faixa, plano por semana, compras, cortes de
linha, perda por validade, metas), cada uma ja com os nomes de cliente, cesta, peca e fornecedor e
lendo so a ultima rodada terminada da simulacao, para um relatorio nunca misturar duas rodadas.
O usuario viewer, que so le, tem SELECT nelas e nao pode alterar. A porta do superserver ja era
publicada so em 127.0.0.1. Passo a passo de conexao em docs/POWERBI.md.

Conferencia nova no instalador e no %UnitTest: as views mostram o mesmo que a rodada da simulacao
(504 pedidos, 308,9 esperados no prazo, 82 atrasados, 9425 cestas do plano, 6 compras, 25 cortes,
perda projetada igual). Teste negativo: zerando dentro de uma transacao a chance de 422 pedidos, a
conferencia falha com "on time 0.0 vs run 308.9"; desfeito, passa. Build do zero: CHECK: OK, smoke
OK, 10 testes do IRIS passando.

Falta o arquivo do relatorio (.pbix), que precisa do Power BI Desktop; anotado como pergunta em
aberto. Tambem entrou o primeiro rascunho do README em ingles.

## Etapa 9, parte 7: dashboard nativo no SCO (tarefa 4)

A tarefa 4 pede um dashboard dentro do SCO. Ate aqui a resposta era "KPIs do SCO mais a pagina do
Basket Odds", o que deixava o jurado sem uma tela nativa para abrir. Agora o instalador cria o
dashboard "Basket Odds" no User Portal de analytics do SCO (IRIS BI), pasta "Basket Odds", com seis
widgets: pedidos de loja ja atrasados por cliente, pedidos abertos por prazo (atrasado, vence na
semana, depois), entrega no prazo por fornecedor, estoque por validade, receita por produto e horas
de umidade por zona nos proximos 7 dias.

Decisao: um cubo proprio de pedidos, BOSalesOrders. O SalesOrderCube do SCO decide atraso pelo
relogio real, entao o numero muda de um dia para o outro e nao bate com a data de negocio da base.
O cubo novo usa a mesma regra da simulacao: status Open ou PartialShip e pelo menos uma linha com
cestas ainda por enviar. So o status nao basta: pela SQL sem descontar o que ja foi enviado dariam
93 atrasados, e a rodada tem 82. O mesmo cubo alimenta um KPI novo do SCO, LateStoreOrders.
A receita por produto usa o SalesOrderLineCube do proprio SCO, que nao depende de data.

Decisao: os usuarios de demonstracao (sam e viewer) abrem o dashboard. O portal fica na aplicacao
web /csp/sc, que pede %Ens_Portal, e o User Portal pede %DeepSee_Portal; os dois entraram no papel
de leitura so para uso, sem %DeepSee_PortalEdit, entao eles veem mas nao alteram.

Para quem usa o SCO Workbench, docs/workbench-dashboard.json traz os mesmos quadros no formato do
layout do Workbench, sobre os KPIs e os cubos. Esse arquivo nao foi testado num Workbench rodando.

Conferencia nova no instalador e no %UnitTest: cada widget aponta para um pivot salvo, cada consulta
roda e devolve linhas, e pedidos abertos e atrasados no cubo batem com uma contagem SQL escrita a
parte e com a ultima rodada (504 e 82). Teste negativo: um widget apontando para um pivot que nao
existe e uma contagem de atrasados deslocada precisam ser apontados, senao a conferencia falha; ela
apontou os 3 problemas. Antes disso, com o cubo vazio por um erro de compilacao, a mesma conferencia
falhou com "open orders cube 0 sql 504", como devia.

Um tropeco repetido: postcondicional com espaco fora dos parenteses nao compila. Build do zero:
CHECK: OK, smoke OK, 11 testes do IRIS passando.

## Etapa 9, parte 8: ajustar a compra sugerida e planejar uma compra livre

Ate aqui o planejador so podia aprovar ou rejeitar a compra exatamente como a simulacao sugeria.
Agora ele pode mudar quantidade, fornecedor ou dia do pedido de uma compra sugerida, e tambem
planejar uma compra que a simulacao nao sugeriu. Os dois caminhos sao medidos antes de gravar.

GET /buy/preview?item=&supplier=&units=&orderBy= roda a mesma simulacao da rodada, com as mesmas
sementes, com e sem a compra. "Sem" e o que o SCO tem mais as decisoes ja aprovadas aqui, entao a
resposta e o efeito dessa compra por cima do que ja foi decidido: pedidos e cestas no prazo, perda
por validade, quantas unidades da propria compra vencem sem uso e o dia em que chega em 9 de 10
futuros. Leva cerca de 7 segundos.

POST /actions aceita units, supplier e orderBy numa compra sugerida (origem "adjusted") e ref "new"
com item, supplier, units e orderBy para uma compra livre (origem "planned"). A acao guarda o que
foi sugerido, a linha de auditoria diz o que mudou ("units 5367 -> 2683") e o efeito medido vai
junto, como texto, para o registro e para o issue do SCO. Aprovada, ela conta como a caminho nas
proximas rodadas, igual a uma sugerida, e vira "pedida" quando aparece a linha de pedido no SCO.
Nada e escrito nas tabelas de pedido do SCO.

Decisoes:
- Fornecedor que nunca entregou a peca pode ser escolhido. O prazo dele vem dos outros
  fornecedores da peca, e a resposta diz isso. Uma sugestao sem fornecedor conhecido pode ser
  aprovada quando o planejador indica um.
- Dia do pedido ja vencido na sugestao conta como hoje, igual a tela do plano de compras.
- Compra livre so pode ser aprovada; rejeitar algo que ninguem sugeriu nao faz sentido.
- Limite de 100.000 unidades por compra, e so pecas usadas em alguma receita (BOM).

Achado ao conferir: comprar mais nem sempre da mais cestas no prazo. PART008 de SUP-0001: 4.000
unidades dao +2.215 cestas no prazo e as 5.367 sugeridas dao +1.455, embora a falta da peca caia
sempre. As semanas do plano que ja passaram do prazo continuam sendo montadas, atrasadas, e
consomem pecas compartilhadas que serviriam cestas ainda no prazo. Mantive a regra atual, porque
muda-la altera todos os numeros ja conferidos; ficou como pergunta em aberto. A primeira versao da
conferencia supunha que metade das unidades nunca ganha mais, e falhou exatamente por isso; ela
passou a conferir o que vale sempre: com menos unidades a peca falta em mais cestas.

Conferencia nova no instalador e no %UnitTest (dentro de uma transacao desfeita no fim): a previa
da primeira compra sugerida mede ganho; duas previas tem a mesma base; aprovar com metade das
unidades grava "adjusted" com a sugestao guardada, a auditoria com a mudanca, o issue do SCO com a
origem e o plano de compras passa a sugerir menos (10.653 -> 7.970); uma compra livre grava
"planned". Testes negativos: zero unidades (400), fornecedor inexistente (404), peca fora das
receitas (404), dia depois do horizonte (400), rejeitar compra livre (400) e mudar quantidade de
uma reducao (400), os 6 recusados. Depois de rodar, nenhuma acao e nenhum issue ficam gravados.
Quatro testes novos em pytest e quatro verificacoes novas no smoke.

## Etapa 9, parte 9: cobertura de estoque por peca

O planejador via o estoque espalhado: validade numa tela, compras em outra, chance dos pedidos em
outra. Faltava a pergunta mais simples: ate quando cada peca dura? GET /stock responde por peca:
o que esta em estoque e quanto disso ainda pode ir para loja (mais de 21 dias de validade), o que
esta a caminho (em transito, saldo das linhas de pedido abertas, compras aprovadas aqui), o que e
devido ate o horizonte e o ultimo dia coberto em 9 de 10 futuros. Ordena pela que acaba primeiro e
classifica: falta em ate 7 dias, falta antes do horizonte ou coberta. ?item= traz uma peca so.

Decisao: a cobertura vem da tabela BuyNeed da rodada, a mesma conta do plano de compras, em vez de
uma conta nova de "dias de estoque" por media de consumo. Media esconde o que importa aqui: a
demanda do Natal e concentrada e o lote vence. Assim a tela de estoque, o plano de compras e a
chance dos pedidos nunca discordam. O custo: uma compra aprovada depois da rodada ja aparece em
approvedHere, mas so entra na cobertura na rodada seguinte; a resposta diz isso.

Na base do concurso: 16 pecas, 1 em falta ja (PART008, os chocolates, faltam a partir de hoje em 1
de 10 futuros e no futuro tipico a partir de 23/12), 2 antes do horizonte e 13 cobertas.

Conferencia nova no instalador e no %UnitTest: por peca, o estoque e o "a caminho" da API sao
iguais ao que o motor Python le do SCO por conta propria; a divisao por validade soma o estoque; e
toda peca que ainda falta no horizonte tem compra no plano, e nenhuma coberta tem. Teste negativo:
uma unidade a mais no estoque de uma peca precisa ser apontada. Na primeira versao a API devolvia
tudo zerado (o laco pegava o valor do no em vez da subarvore da peca) e a conferencia falhou em
todas as 16 pecas, como devia.

## Etapa 9, parte 10: quem esta logado, de onde vem o numero e o "?" de cada numero

Tres pecas da API que a tela vai usar, pensando no Sam e no jurado:

- GET /me diz o usuario, o papel (planner aprova; viewer so le) e canApprove. A tela esconde os
  botoes de aprovar de quem nao pode, mas quem decide e o servidor: todo POST confere o recurso
  BasketOdds_Approve de novo. O smoke confere que o viewer recebe false e o sam recebe true.
- GET /status passou a trazer a rodada inteira por tras dos numeros: quando rodou, quanto tempo
  levou, quantos futuros, a semente, a regra de alocacao, os 21 dias para loja, se a rodada e da
  data de negocio atual, o resultado da ultima checagem de dados (regras, regras com achados,
  linhas) e a proxima rodada diaria. Os campos antigos continuam, para o healthcheck.
- GET /explain e o glossario do "?": para cada campo numerico, o que significa e como e calculado,
  em linguagem de planejador. ?field= traz um so.

Decisao: o glossario e por nome de campo, nao por tela. O mesmo nome tem o mesmo significado em
qualquer resposta (units, value, basketsOnTime), e isso virou regra conferida: um campo novo sem
explicacao quebra o build.

Conferencia nova no instalador e no %UnitTest: percorre as respostas de 15 rotas de leitura (status,
me, estoque, validade, compras, previa, backtest, saude dos dados, acoes, metas, simulador de meta,
proximo lote), junta o nome de cada campo numerico e exige uma explicacao para cada um, e o
contrario: explicacao que nenhuma resposta usa e lixo. Hoje sao 87 campos. Na primeira rodada faltou
"shipments" do backtest e a conferencia apontou. Teste negativo: tirando uma entrada do glossario, a
conferencia precisa apontar esse campo.

Login na tela: a API ja usa senha (HTTP Basic) e nunca acesso anonimo. A tela de login de verdade
entra com a interface, seguindo o prototipo v3 aprovado; por enquanto /me e o que ela vai consultar.

## Etapa 9, parte 11: desfazer uma decisao sem apagar nada

O Sam erra, ou o fornecedor liga de volta. Ate aqui so dava para cancelar uma acao aprovada. Agora
POST /actions/{uid}/undo {note} desfaz uma decisao gravando um registro novo, nunca apagando:

- aprovada vira cancelada e o issue do SCO fecha como "noLongerValid"; a compra deixa de contar
  como a caminho e o plano volta a sugerir as unidades;
- rejeitada vira "withdrawn" (rejeicao retirada) e a sugestao volta a ficar aberta.

A lista de sugestoes passou a mostrar a rejeicao que esta valendo (campo rejected), porque antes uma
sugestao rejeitada aparecia como se ninguem tivesse olhado, e desfazer nao teria efeito visivel.

Decisoes:
- O que o SCO ja mostra nao se desfaz aqui. Pedida (ha linha de pedido no SCO), chegou ou feita
  respondem 409 dizendo onde mudar: "change or cancel that line in SCO, and Basket Odds follows".
  O Basket Odds nunca escreve pedido no SCO, entao tambem nao apaga.
- Desfazer pede uma nota, como rejeitar, e entra na auditoria com usuario e data.
- Retirar uma rejeicao de compra e recusado se a mesma sugestao ja foi aprovada depois.
- POST /actions/{uid}/cancel continua para quem ja usa; undo cobre os dois casos.

Conferencia nova no instalador e no %UnitTest (transacao desfeita no fim): rejeitar uma reducao a
mostra rejeitada na lista; desfazer a deixa "withdrawn", aberta de novo e com 2 linhas de auditoria;
aprovar uma compra e desfazer deixa a acao cancelada, o issue do SCO fechado como noLongerValid e o
plano sugerindo de novo as mesmas 10.653 unidades de PART008; as duas acoes continuam gravadas.
Testes negativos: desfazer duas vezes (409), sem nota (400), acao que nao existe (404) e compra que o
SCO ja pediu (409 com o motivo), os 4 recusados. Na primeira rodada a propria conferencia errou ao ler
a nota com MAX, que devolve o texto em maiusculas; passou a ler a linha direto.

## Etapa 9, parte 12: auditoria campo a campo (Community Idea DPI-I-978)

Bonus da ideia da comunidade "Audit Trail History at the Field Level". Ate aqui a auditoria guardava
cada mudanca de status de uma acao. Agora cada campo de uma compra, reducao ou meta fica guardado
quando muda: valor antigo, valor novo, quem, quando e a data dos dados. Fica na tabela
BasketOdds_Data.FieldChange, alimentada por trigger, entao vale tambem para mudanca feita por SQL
direto, e nao so pela API. O detalhe de uma acao (GET /actions/{uid}) e de uma meta mostra a lista
em fieldHistory.

Decisoes:
- Trigger em vez de codigo na API: uma mudanca por fora da API e justamente a que mais precisa
  aparecer.
- As linhas de auditoria nao se alteram nem se apagam: a classe recusa salvar de novo e ha triggers
  que recusam UPDATE e DELETE, tambem na auditoria de status que ja existia.
- Correcao de seguranca encontrada nessa conferencia: o usuario leitor tinha INSERT e UPDATE nas
  tabelas do app, entao alguem conectado por ODBC (o caminho do Power BI) podia mudar uma acao ou
  forjar uma linha de auditoria. Agora o leitor so tem SELECT. Escrever virou direito da API: o
  papel BasketOddsWriter so e concedido enquanto a requisicao roda no web app do Basket Odds.
- Segunda correcao, achada ao testar pela API como o Sam e nao como administrador: desfazer uma
  compra aprovada respondia 500, porque a API de dados do SCO nao lia o issue para fecha-lo. O web
  app do SCO concede o papel SC_SC_Dictionary_All a quem usa a API de dados; o nosso web app passou
  a conceder o mesmo, so durante a requisicao. A mensagem de erro do fechamento agora traz a
  resposta do SCO, que foi o que mostrou a causa.

Conferencia nova no instalador e no %UnitTest (transacao desfeita no fim): decidir uma compra
ajustada grava uma linha por campo (status, unidades, origem, com valor antigo vazio) e o issue do
SCO entra como mudanca; um UPDATE por SQL da nota aparece com o usuario; na tabela inteira, cada
mudanca de status da auditoria antiga tem a sua linha campo a campo, nenhuma faltando. Testes
negativos: UPDATE e DELETE nas duas auditorias sao recusados; o leitor nao consegue inserir,
alterar nem apagar em nenhuma das tres tabelas; e, tirando do web app o papel do SCO, a conferencia
falha dizendo "the REST app does not grant the SCO data role". Pela API, como o Sam: aprovar e
desfazer uma compra responderam 201 e 200, com fieldHistory no detalhe.

## Etapa 9, parte 13: documentacao da API que roda (Community Idea DPI-I-767)

Bonus da ideia da comunidade de documentacao interativa da API, no estilo Swagger. Duas pecas:

- GET /api/basketodds/v1/openapi.json descreve todas as rotas em OpenAPI 3. A lista de rotas nao e
  escrita a mao: vem do mapa de rotas real da classe REST. A mao fica so o texto de cada rota
  (resumo, parametros com exemplo, corpo de exemplo, respostas possiveis e se precisa de
  planejador), numa tabela em BasketOdds.API.Docs.
- A pagina /basketodds/api-docs/index.html lista as rotas por assunto, com os exemplos ja
  preenchidos e um botao "Try it" que chama a API com o usuario que entrou. Na resposta, cada campo
  que tem significado no glossario aparece sublinhado e mostra o texto do "?" ao passar o mouse.
  Quem entra como viewer ve nos botoes de escrita que vai receber 403.

Decisoes:
- A pagina e arquivo estatico num web app proprio, sem senha, porque nao tem dado nenhum; ela pede
  usuario e senha num formulario e manda a cada chamada da API, que continua exigindo senha. A senha
  fica so na memoria da pagina enquanto ela esta aberta. A primeira tentativa foi a API servir a
  pagina e fazer o navegador pedir a senha; o IRIS respondia 404 a qualquer pedido sem senha quando
  a classe REST trocava o login, entao ficou o caminho do arquivo estatico, que tambem e onde a
  interface vai morar.
- A pagina so carrega script e estilo do proprio servidor e so conversa com ele (politica de
  seguranca de conteudo na propria pagina); o JSON da resposta e montado como texto, nunca como HTML.
- O exemplo de cada GET sem uid tem que responder 200: o smoke roda todos eles a partir do proprio
  openapi.json. As rotas com uid ficam de fora porque quais existem depende do que foi decidido.

Conferencia nova no instalador e no %UnitTest: toda rota do mapa tem descricao, com resumo,
respostas, uid de exemplo e corpo de exemplo nos POST; o openapi.json tem uma operacao por rota (21)
e um exemplo por GET sem uid (14); o web app da pagina nao roda codigo, nao concede papel e tem os
tres arquivos. Testes negativos: uma tabela sem GET /stock e com uma rota inventada e pega pelos
dois lados; com os arquivos fora do lugar a conferencia falha dizendo qual falta. No navegador,
com um usuario leitor de teste criado e apagado so para isso: senha errada e recusada na pagina,
GET /stock responde 200 com os campos explicados, POST /actions responde 403 e nao ha violacao da
politica de seguranca.
O primeiro build do zero desta parte falhou: a classe da documentacao nao herda de nenhuma outra e
usava um metodo que so existe nas classes de objeto. Passou a usar a funcao $classname().

## Etapa 9, parte 14: dataset proprio, a semana de tempestade

O bonus pede um dataset proprio usado como entrada. Decidimos (pressuposto do PLAN.md) por um
cenario em cima dos dados do concurso, e nao um dataset novo do zero: assim tudo o que o app ja faz
roda sobre ele. Fica em data/scenarios/storm-week, com README proprio:

- weather.csv: a semana de 11 a 17/12 no mesmo CSV que o pipeline de clima le. Fora da tempestade
  sao as horas da previsao gravada; de 14/12 12:00 a 16/12 06:00 passa uma tempestade de 42 horas
  (umidade 88 a 98%, chuva ate 4 mm por hora, vento ate 52 km/h).
- zone-readings.csv: um sensor de umidade por zona do armazem, de hora em hora, 501 leituras (o da
  doca fica 3 horas sem sinal). E o furo anotado na etapa 4: o modelo de zonas nunca tinha sido
  comparado com sensor.
- supply-shipments.csv: as 21 entregas de fornecedor ainda na estrada com chegada prevista para 14,
  15 ou 16/12 passam a chegar 2 dias depois (estradas fechadas), nas colunas do SCO.

Os tres arquivos saem de scripts/make-storm-week.py com semente fixa. As leituras usam a mesma
fisica da estimativa, mas com o predio como ele "e de verdade" (doca e perimetro deixam entrar mais
ar de fora do que a nossa configuracao) e ruido de sensor. Resultado: a estimativa fica 2 a 4 pontos
mais seca que os sensores na doca e no perimetro, e o app mostra essa diferenca.

Liga e desliga: sh scripts/scenario.sh storm-week, e sh scripts/scenario.sh base para voltar.

Decisoes:
- Hora com leitura de sensor usa a leitura; a estimativa fica guardada ao lado para comparar. A issue
  de umidade no SCO passa a dizer quantas horas foram medidas, e "estimated" so fica verdadeiro se
  alguma hora do periodo foi estimada.
- Tudo o que o cenario muda fica anotado antes (as chegadas previstas originais no SCO), entao
  desligar devolve cada valor. Os arquivos sao conferidos antes de mudar qualquer coisa: zona que nao
  existe, leitura repetida ou chegada prevista diferente da que esta no SCO recusam o cenario inteiro.
- O tempo da tempestade passa pelo mesmo pipeline de Data Integration da previsao, sem atalho.
- GET /status mostra em qual dado os numeros estao (scenario) e, por zona com sensor, leituras, vies,
  erro medio e pico medido, cada um com o seu "?".

Defeito achado no caminho: um periodo de umidade que a previsao nova deixava de mostrar continuava
com a issue aberta no SCO para sempre, porque a avaliacao so criava e atualizava. Agora ela fecha
como "no longer valid" o que nao aparece mais. Isso tambem vale para a atualizacao diaria do tempo.

Conferencia nova no instalador (arquivos e teste negativo) e no %UnitTest (liga e desliga): os
arquivos tem 168 horas, 501 leituras e 21 entregas; uma copia com uma zona inventada, uma leitura
repetida e uma entrega com chegada errada e recusada com os tres motivos, sem mudar nada; um nome de
cenario que nao existe e recusado. Ligando: 501 leituras, 501 zona-horas medidas e todas iguais a
leitura, as 21 entregas com a chegada nova, a hora de 15/12 09:00 com 98% e 4 mm, periodos de umidade
apoiados em leitura; ligar de novo nao muda nada. Desligando: as 21 chegadas de volta, nenhuma
leitura, o tempo da previsao de volta e o mesmo numero de periodos de umidade de antes (9).
Tres erros que a propria conferencia pegou na primeira rodada: temperatura "15.0" recusada porque o
texto era comparado com o numero; status "Shipped" do SCO comparado com "SHIPPED" fora do SQL; e os
campos novos da tabela de umidade colocados no meio dela, o que embaralhou a leitura das linhas antigas
(passaram para o fim).

## Etapa 9, parte 15 - analise de issue pelo caminho do SCO

Por que: no webinar de abertura o time do SCO apresentou como valor do produto a sequencia KPI,
issue, analise de issue (gravidade, urgencia, opcoes e uma recomendacao) e workflow. No Workbench
1.1.0 a analise e um business process que recebe o objeto da issue e devolve uma recomendacao de uma
linha, que a tela de issues do SCO mostra. O Basket Odds ja calculava a recomendacao (medida pela
simulacao), mas so escrevia texto na issue. Agora entrega pelo caminho que o SCO espera.

Como o SCO faz (lido no codigo do Workbench e conferido no SCO 1.7.3):
- a issue tem o campo processName; uma tarefa do SCO, a cada minuto, cria a analise de toda issue
  aberta com processName e sem analise;
- a fila "Queue Issue Analysis" manda um IssueAnalysisRequest para o item da production com esse
  nome; a fila anda uma analise a cada 30 segundos (CallInterval do proprio SCO, que nao mexemos);
- o processo abre a linha de analise, grava recommendation (128), supportingData (512) e o status.

O que entrou:
- BasketOdds.SCO.AnalysisProcess, em BPL, com a arvore visivel no Portal. Tres problemas:
  - fornecedor atrasado: o atraso poe cestas em risco? nao: acompanhar. sim: entregar no dia
    previsto salva cestas? sim: "Ask SUP-0004 to deliver PART008 by 2026-12-23: +81 baskets on time
    (121 at risk)"; nao: comprar pelo plano de compra;
  - meta em risco: 90% ou mais: nenhuma acao; ainda da tempo de pedir: o que comprar e ate quando;
    senao: reduzir a meta ou mudar a data;
  - umidade: acima do limite de agir: proteger os lotes; senao: vigiar a zona.
- Issue nova de fornecedor atrasado (BasketOdds.Engine.LateShipments): cada entrega medida pela
  rodada como causa de cestas atrasadas vira uma issue no SCO, sobre a linha do pedido de compra ou o
  envio em transito. Fecha sozinha quando a rodada nova deixa de medir risco.
- As issues de meta, umidade e fornecedor atrasado levam processName. As de acoes aprovadas nao: nelas
  a decisao ja foi tomada por uma pessoa.
- Quando a rodada diaria muda os numeros de uma issue aberta, o app pede ao SCO uma analise nova (o
  SCO so analisa sozinho issue nova). Se ja houver uma rodando, espera a proxima.

Decisoes:
- As perguntas da arvore leem so tabelas (a rodada mais nova), entao o mesmo calculo serve para a
  conferencia.
- Mesmas regras dos processos do Workbench para o 1.7.3: abrir a linha que o roteador criou, nunca
  atribuir issueId, salvar so a analise e marcar o status final no proprio processo. Erro vira analise
  "failed" com o motivo, sem derrubar a fila.
- O container passou a ter limite de memoria (4 GB, sem swap extra), de CPU (2), de processos (1024)
  e de log (3 arquivos de 10 MB) no docker-compose.yml: o app nao pode levar a maquina junto.

Conferencia nova no instalador e no %UnitTest (AnalysisCheck):
- o processo, a fila e o roteador do SCO estao na production e ligados;
- toda issue aberta que aponta para o processo tem analise completa, e a recomendacao e igual a que
  regras escritas a parte (sem usar a arvore) esperam dos mesmos numeros; o caminho gravado tambem;
- teste negativo: uma issue de meta sem meta por tras termina em analise "failed" com "Goal ... not
  found", e a issue e a analise de teste sao apagadas. (Uma issue sobre um registro que nao existe
  nem chega a ser criada: o proprio SCO responde 404.)
Resultado: 9 issues analisadas pelo SCO (5 fornecedor atrasado, 4 umidade), todas como esperado.

Tropecos: macro do ObjectScript quebrada em duas linhas nao compila (montar a mensagem antes); e os
atrasos que custam cestas sao quase todos de linhas de pedido ainda nao enviadas, nao de envios em
transito, entao a issue cobre os dois.

Defeito da parte 14 que so o build do zero pegou: os campos dos sensores (readings, bias,
meanAbsError, peakMeasured) tem "?" no glossario, mas fora do cenario storm-week o /status nao traz
nenhum sensor, e a conferencia do glossario acusou "explicado mas nenhuma resposta tem". A linha de
sensor agora sai de um metodo so (SensorRow), e a conferencia usa esse formato mesmo sem cenario ligado.

Limites conferidos com o container rodando sob eles: numa rodada completa das odds o pico foi 436 MB
de memoria e 1,1 CPU, longe dos 4 GB e 2 CPUs; nenhum processo morto por falta de memoria. Build do
zero com todas as conferencias, smoke 54 ok e 19 testes de unidade ok (TestAnalysis novo).

## Etapa 9, parte 16 - relatorio do Power BI

O bonus de BI tinha as seis views de leitura, mas nenhum relatorio pronto. Agora tem:
powerbi/BasketOdds.pbix, quatro paginas para a Sam:
- This week: pedidos abertos, quantos devem sair no prazo, quantos ja atrasaram, parte do plano no
  prazo e estoque que vence sem uso; cestas por faixa de chance; os pedidos com menor chance e a
  peca que os segura.
- Demand plan: cestas por semana no prazo, atrasadas e sem pecas, com filtro por cesta; a peca que
  falta por cesta e semana.
- Buy and cut: compras a fazer e linhas de compra a cortar.
- Shelf life: valor vencido, com menos de 21 dias e que vai vencer sem uso, por item.

Decisoes:
- O relatorio tambem fica como projeto do Power BI (.pbip): modelo em TMDL e paginas em PBIR, texto
  que da para ler num diff. Um script (scripts/make-powerbi.py) escreve o projeto a partir de uma
  lista de tabelas, medidas e visuais; o .pbix sai de abrir o projeto e salvar.
- Cada tabela e um SELECT * de uma view pelo driver ODBC do IRIS, com servidor e porta como
  parametros. Nenhuma regra mora no relatorio: tudo continua no IRIS, onde a API e os testes conferem.
- O usuario e o viewer, que so le. O arquivo guarda os dados do ultimo refresh, nunca a senha.
- Os cartoes mostram o valor inteiro ($885,010), nao a unidade que o idioma de quem abre escolheria.
- Visual com as cores do app (tema proprio no projeto): fundo cinza claro, cartoes brancos, verde no
  prazo, ambar em risco ou atrasado, vermelho sem pecas ou dinheiro perdido; cada pagina abre com o
  titulo e a decisao que ela ajuda a tomar; colunas com nomes legiveis; uma barra por semana no plano.
- Se o refresh parar com "License Violation", a edicao Community do IRIS ficou sem conexoes (o refresh
  abre uma por tabela ao mesmo tempo): fechar outros clientes SQL e atualizar de novo.

Conferencia: os cartoes batem com a API na mesma rodada (504 pedidos abertos, 308,9 esperados no
prazo, 82 ja atrasados, 51,1% do plano no prazo, 4817,2 de 9425 cestas, $885,010 vencendo sem uso;
6 compras e 25 linhas a cortar). Teste negativo: pelo ODBC o viewer nao consegue apagar nem
alterar nada nas views.


## Etapa 9, parte 17 - o app de verdade, na API, e o simulador com compra

O prototipo v3 (aprovado como direcao) virou o app em src/web/app: as mesmas telas, agora lendo a API
ao vivo em vez de um JSON congelado. Login como na pagina da API: a senha fica so na memoria da pagina
e vai em cada pedido (HTTP Basic). O que o /me diz manda na tela: o viewer ve tudo e todo botao de
gravar fica desligado, com um aviso no topo.

Rotas novas para nao montar a tela com dez chamadas:
- GET /board: o que as telas leem da rodada mais nova (pedidos, plano por semana, fornecedores, linhas
  de compra abertas, lotes, receita por cesta, zonas, limites, umidade de 7 dias, periodos umidos e
  issues abertas pelo app).
- GET /reach: a tabela do simulador de metas, gravada no fim de cada rodada (Data.Reach): por cesta e
  dia, quantas cestas da para montar em 21 quantis dos futuros; por peca, o que sobra livre; e o dia
  em que um pedido feito hoje chega, pelo fornecedor mais rapido (90% das entregas).
- GET /goal ganhou withPurchase (a chance se a Sam comprar, e o plano) e ?quick=1 (100 futuros, sem a
  busca do primeiro dia seguro, que o app ja le do /reach).

O simulador, redesenhado depois da duvida da Sam ("a curva so desce, entao nao posso ter mais
demanda la na frente?"). A curva conta so o estoque e o que ja foi pedido: sobe quando as entregas
chegam e cai quando os pedidos das lojas e o vencimento levam as pecas. Faltava dizer o que uma compra
muda. Agora:
- uma linha "um pedido feito hoje chega aqui" no dia de chegada do fornecedor mais rapido, e daquele
  dia em diante uma faixa verde: qualquer meta ali e alcancavel comprando para ela;
- a meta vira uma barra: a parte que o estoque cobre e a parte que a compra tem que trazer;
- tres numeros: sem comprar nada (chance e o maximo seguro), comprando para as cestas que faltam (a
  chance simulada com a compra como entrega) e ate quando pedir (o melhor dia e o ultimo);
- a linha do plano: quantas unidades de qual peca, de qual fornecedor, em que dia, e "nao antes de"
  quando comprar cedo faria o lote chegar perto demais do vencimento no dia da meta;
- um botao para aprovar cada compra do plano, que vai como compra planejada (POST /actions, ref new) e
  passa pela mesma medicao e trilha de auditoria das sugestoes.
Exemplo da base: 1.500 Chocolate Deluxe ate 23/12. Sem comprar: 0%, o maximo seguro e 945. Comprando
1.664 Dark Chocolate Santas da North Pole Confections em 15/12 (ultimo dia 16/12, chega ate 22/12 em 9
de 10 entregas, $5,408): 93%.

Decisoes:
- O app e HTML e JavaScript puros servidos pelo IRIS, sem etapa de build: o mesmo container entrega
  tudo e o jurado nao instala nada.
- Os dados chegam um pedido por vez. A edicao Community do IRIS tem poucas conexoes, e o Power BI ja
  mostrou o que acontece quando um cliente abre varias ao mesmo tempo.
- A resposta com compra leva alguns segundos (e a simulacao inteira de novo). O app mostra na hora a
  estimativa pela tabela do /reach, marcada como estimativa, e troca pelo numero simulado quando ele
  chega; so pede quando os controles param, e um pedido por vez.
- Toda gravacao vai para a API e o app le os dados de novo: nada de estado so na tela. Aprovar um grupo
  (todos os lotes vencidos, os cortes da semana) e um POST por linha, cada um com sua issue no SCO.
- O piloto automatico do prototipo ficou de fora: nao tem regra no servidor, e uma decisao que so
  existe na tela nao passa pela auditoria. Fica anotado como ideia.
- A aba de compras aprovadas mostra os status reais (aprovada, pedida no SCO, chegou, rejeitada), e
  cada cartao abre a trilha da acao com o botao de desfazer.
- Pedidos da API sem cache do navegador: depois de gravar, a releitura nao pode vir de uma copia velha.

Conferencias: o glossario ganhou 40 campos que o /board e o /reach trazem (zonas, fornecedores, plano,
umidade); a conferencia do "?" passa com 131 campos numericos. O smoke confere a pagina do app sem
senha, o /board com e sem senha, o /reach e o /goal com compra. Todas as telas, abas e gavetas abertas
uma a uma sem erro no console; os corpos dos POST conferidos (umidade com nota, aprovacao em grupo,
compra do plano, meta); viewer com todos os botoes de gravar desligados. Teste negativo: aprovar umidade
sem nota nao envia nada, e senha errada volta para o login.

## Etapa 9, parte 18 - o plano da meta olha validade, umidade e capacidade do fornecedor

Depois de testar o simulador, a Sam perguntou tres coisas: a compra chega com validade boa, pega
umidade, e quando comprar para ficar na melhor faixa. E mais uma: quanto cada fornecedor consegue
entregar, porque isso limita quantas cestas da para prometer.

Validade: ja estava no motor (o lote comprado vence na chegada mais a vida de uma entrega nova da peca,
e so conta se tiver 21 dias no dia da meta), mas nao aparecia. Agora cada compra do plano diz a janela
de chegada (rapida, 1 em 10 entregas; lenta, 9 em 10) e quantos dias de validade o lote ainda tem no
dia da meta nos dois casos. O "nao antes de" continua: comprar cedo demais faz a entrega rapida chegar
perto do vencimento.

Melhor dia: o plano pede no ultimo dia em que ate a entrega mais lenta do historico ainda chega a
tempo. E o lote mais fresco possivel sem apostar no atraso; o app explica isso na linha do plano.

Umidade: a entrega chega pela doca, a zona mais umida. Para a janela de chegada o plano le a previsao
da doca e compara com o limite da categoria da peca. Na base: 1.664 Dark Chocolate Santas chegam de
17 a 22/12, a doca chega a 94% no dia 17 e chocolate pede acao acima de 70%; o plano manda levar o lote
para o nucleo no dia em que chegar. Se a chegada cai depois do fim da previsao, o app diz isso e nao
inventa numero; a meta e conferida de novo toda manha.

Capacidade: o SCO nao tem campo de capacidade de fornecedor. O que o historico prova e o maior volume
de uma peca pedido a um fornecedor numa semana (segunda a domingo): de 1.720 a 5.400 unidades, e
nenhuma linha passou de 500. Esse numero vira o teto semanal. Acima dele a compra e dividida com o
proximo fornecedor que ainda chega a tempo, e o que nenhum consegue fica como "alem da capacidade", sem
compra e com aviso. Vale para o plano da meta e para a sugestao de compra diaria: a sugestao de 5.367
Dark Chocolate Santas da North Pole passava das 3.620 que ela ja fez numa semana.

Decisoes:
- Teto pela semana, nao pela linha: as linhas sao de no maximo 500 unidades, mas o mesmo fornecedor
  recebeu varias na mesma semana. A semana mede o que ele de fato entregou.
- Sem historico de pedidos de uma peca com um fornecedor, nao ha teto (nao ha como medir); o
  fornecedor so entra no plano se ja entregou a peca, porque o prazo vem das entregas.
- A chance com compra simula so o que os fornecedores conseguem; o que fica alem da capacidade nao e
  contado.

Conferencias: testes novos para a validade no dia da meta, a umidade na chegada (com previsao e depois
dela) e a divisao por capacidade na meta e na compra diaria; 53 testes passam. O glossario ganhou os
campos novos (capacityPerWeek, unitsBeyondCapacity, shelfLeftIfFast, shelfLeftIfSlow, storesNeedDays).
A regua de cestas do simulador cresce com o numero digitado, ate o limite da API (20.000); ao arrastar
ela fica parada, para nao passar desse limite.

Simulador mais enxuto: a resposta ficou em tres numeros (sem comprar, comprando, pedir ate) e uma linha
por compra, com o porque do dia, a validade e a umidade recolhidos em "Why this day". Sairam o botao de
aprovar compra direto do simulador e o bloco repetido da promessa segura; aprovar continua no Today e em
Purchases, a partir da meta salva. Com isso o grafico aparece na primeira tela. Um calendario de
planejamento foi testado e descartado: repetia a agenda do Today e a linha do tempo de compras.

Usabilidade, a partir do estudo dos vencedores anteriores: menos numeros por tela e um caminho guiado.
- Today ficou com as decisoes, os KPIs e "Can we make it?"; sairam a faixa da noite, a linha "If
  skipped" de cada decisao, o mapa de calor e a agenda, que repetiam o que ja estava na tela.
- O menu passou de 9 para 6 itens: Purchases e Suppliers, Humidity e Expiry, Proof e History viraram
  abas da mesma pagina. No celular os 6 cabem na barra de baixo, sem o "More".
- Tour de 2 minutos em 5 passos: cada passo abre a tela, destaca a parte que importa, esmaece o resto
  e explica num balao. A tela fica travada enquanto o tour esta aberto (Esc ou "End tour" liberam),
  para nao misturar o tour com aprovacoes de verdade. No celular o balao fica fixo embaixo.
- Aprovar mantem a modal aberta: um aviso de "Saving" e a proxima decisao entra deslizando.
- Cestas no simulador: botoes -100, -10, +10 e +100 em volta do campo, no lugar da regua, que
  parava no maximo calculado e nao deixava chegar a 20.000.
- As modais de umidade listam os lotes expostos (lote, item, unidades, validade), pela mesma regra
  que os conta; antes o app dizia "Move 4 lots" sem dizer quais. Os dados nao tem posicao de
  prateleira, so a zona.

Correcao: o pedido de antecipar uma entrega (rush) e gravado como po|linha ou so|linha, e a sugestao
traz so a linha. O app nao reconhecia o rush ja aprovado e oferecia aprovar de novo, e a API recusava
com "Already decided". O app agora compara pela linha.

Velocidade da meta com compra (GET /goal): de cerca de 2,2 s para cerca de 1,45 s. A conta de estoque
de cada pedido para de somar lotes quando ja ha o suficiente, e a simulacao de uma meta para no dia da
meta, em vez de seguir ate o fim do horizonte. Os sorteios acontecem antes e depois do laco de dias,
entao cada futuro tem a mesma sorte: o resultado ficou identico ao anterior (comparado para metas de
12, 30 e 50 dias) e os 53 testes passam. Enquanto calcula, o simulador mostra um indicador de espera.

## Etapa 9, parte 19 - metas viram pedidos prometidos

Problema: uma meta salva era checada sozinha contra os pedidos aceitos, mas nao reservava nada. Duas
metas do mesmo produto contavam o mesmo estoque, e a simulacao seguinte nao sabia que aquelas cestas
ja tinham dono. Uma meta tambem nao existe no SCO: era uma tabela nossa.

Decisao: a meta sai e entra o pedido prometido. O simulador continua como "e se", e o botao "Check and
promise" faz a checagem no servidor antes de escrever qualquer coisa:
- o pedido novo entra na fila pelo dia de embarque, pela mesma regra (EDD) de todo pedido de loja;
- o motor roda os mesmos futuros com e sem ele. O pedido novo sorteia o atraso de manuseio numa
  sequencia propria, entao os pedidos aceitos tem a mesma sorte nas duas rodadas e qualquer mudanca
  neles e efeito do pedido novo. Conferido: um pedido de 1 cesta 45 dias a frente muda 0 dos 504
  pedidos;
- pode prometer se as pecas ficam prontas no dia em 9 de 10 futuros (com as compras que ele precisa,
  aprovadas junto) e nenhum pedido aceito perde 5 pontos ou mais. A chance de tambem embarcar no dia
  aparece ao lado, mas nao decide: a promessa nao muda o manuseio do armazem.

Prometido, ele vira um pedido de venda do SCO (SalesOrder e SalesOrderLine, status OPEN, dataSource
BasketOdds, mesmo uid). Nao e uma tabela paralela: a proxima promessa e a proxima rodada contam as
pecas que ele leva, e o SCO o mostra como os outros. Cancelar poe o pedido como CANCELLED e libera as
pecas. Toda manha o pedido e checado de novo (tirado e posto de volta na fila, para a resposta dizer
tambem o que comprar); abaixo de 90% abre ou atualiza uma issue do SCO com o mesmo uid, e a analise de
issues do SCO recomenda comprar ou mudar a data. Quando o SCO mostra o pedido embarcado, ele sai da
checagem.

Pressupostos: o valor do pedido usa o preco da linha de pedido de loja mais recente da cesta; o local
de entrega e o do cadastro do cliente. Os dois ficam no pedido, para conferencia.

Conferencias: checagem de instalacao em transacao desfeita no fim. Recusa um pedido impossivel e um
que precisa de compra sem a compra (nada e escrito); promete um que cabe (pedido OPEN no SCO, lido pelo
motor); promete um que precisa de compra, com a compra aprovada; cancelada a compra, a checagem diaria
poe o pedido em risco com issue aberta; cancelar o pedido fecha a issue e o pedido. As aprovacoes
mudam o que cabe, entao a checagem procura o tamanho que precisa de compra no dia em vez de fixar um
numero. A view de BI Goals virou PromisedOrders, com a mesma tabela no Power BI. 7 testes novos do
motor; o smoke ganhou a leitura da checagem e as recusas (viewer nao promete nem cancela, loja e pedido
inexistentes dao 404).

Velocidade da promessa: a checagem levava 3 a 4 s e prometer refazia tudo, mais uma simulacao por
compra aprovada junto. Agora a resposta fica guardada por uma impressao digital dos dados (qualquer
mudanca no SCO ou aprovacao aqui muda a impressao, entao nunca vale para dados velhos). A rodada sem o
pedido novo e a mesma para qualquer checagem do dia e tambem fica guardada, e a rodada diaria ja a
deixa pronta. Medido: checar de novo o mesmo pedido 0,6 s; outro pedido 2 a 2,4 s; prometer logo depois
de checar 1,8 s (antes 4,2 s). As compras aprovadas com a promessa usam a medicao da propria checagem.
As linhas do banco podem vir em outra ordem em outro processo; a impressao ordena as linhas, como o
motor ja faz. Prometer e cancelar mostram um aviso de espera na modal.

A loja saiu do painel do simulador e foi para a modal de prometer, junto com a nota (PO da loja). A
loja nao muda a chance: a fila vai pela data de embarque. Ela so existe porque o pedido de venda do
SCO precisa de cliente e endereco de entrega. A checagem guardada vale para qualquer loja, entao trocar
a loja na modal nao roda a simulacao de novo.

## Etapa 10 - o Sam na segunda de manha

Releitura do enunciado: o Sam e gerente do armazem, e a pergunta dos jurados e "would Sam use this on
a Monday morning in December?". O app falava como planejador (chance de pedido, simulador de promessa
no topo) e, pior, varias decisoes nao traziam o dado para agir. Passamos tela por tela perguntando "o
Sam consegue fazer isso agora, sem abrir o SCO para descobrir o identificador?".

O que faltava para agir, e o que mudou:

- Pedir para o fornecedor adiantar: nao dizia de que pedido de compra falar nem que data cobrar. Agora
  traz PO e linha, se ja esta no caminhao, a data combinada e a data esperada. A data combinada esta
  na entrega (SupplyShipment), nao no pedido; por isso o /board ganhou a lista "inbound".
- Reduzir linha de compra: agora com PO e linha.
- Baixa de vencidos: agora com o lote e a zona.
- Nao existia a lista do que esta atrasado agora, o problema 1 do enunciado. O /board ganhou
  "inbound": toda entrega nao recebida, com a data combinada e os dias de atraso. Nos dados do
  concurso sao 22 atrasadas (bate com o CSV) e 79 para os proximos 7 dias. Virou a tela Late
  deliveries, com o que dizer na ligacao.
- Mover lote na umidade nao era gravado: o "Mark checked" fechava a issue, mas a zona do lote nao
  mudava, e no dia seguinte a mesma acao voltava. Agora, quando a acao do periodo e mover para o
  nucleo, concluir grava os lotes no nucleo, com o uid da acao como motivo. A tela avisa quando a
  zona de um lote ainda e a suposta pela categoria (o SCO so conhece o armazem, nao o rack).
- Periodo de atencao (abaixo do limite de acao) mandava mover 50 lotes e 65 mil unidades, enquanto a
  propria analise de issues do SCO dizia "watch". Agora a acao e conferir; mover fica so para o
  periodo critico.
- O titulo da umidade dizia sempre "Move", mesmo quando a acao era o desumidificador.
- Na sexta, so entravam nas decisoes os periodos de ate 1 dia. O pior da semana (96% na doca, segunda
  14h) ficava fora, e o Sam ia para o fim de semana sem decisao. Agora a janela vai ate o fim do
  proximo dia util.
- O cartao de cada zona usava o limite do biscoito; agora usa o limite mais baixo do que a zona guarda
  (a doca guarda embalagem, que aguenta 85%).
- Proximo lote: mostrava LOC-WARE-001, que e o armazem. Agora mostra a zona, e com qty devolve a lista
  de lotes que cobre a quantidade a separar, na mesma ordem. A resposta da tarefa 2 sem qty nao muda.
- Aprovar compra parecia comprar. O botao agora diz que o PO e lancado no SCO; o Basket Odds acha o
  PO la na manha seguinte, como ja fazia. Nao criamos o PO daqui: a compra e do Sam, no sistema dele.
- Pedido de loja atrasado: numero inteiro, se sai hoje, e as entregas que trazem a peca que falta.

Tela e navegacao: a Today abre com uma linha por problema do enunciado (fornecedor atrasado, estoque
vencendo, umidade, pedidos de loja), os KPIs da tarefa 4 com link para o dashboard do SCO, as decisoes
agrupadas pelos mesmos problemas e a lista de entregas para cobrar. Saiu o simulador rapido. O menu
segue as tarefas: Today, Suppliers (atrasos, KPI, compras), Stock and lots, Humidity, Store orders,
Promise an order, Proof. O tour de 2 minutos passa pelas 4 tarefas. Trocamos jargao ("futures", "held
by", "rush", "cut") por palavras de armazem.

Conferencias: a checagem de umidade ganhou "periodo de atencao nunca manda mover" e o caminho inteiro
do movimento, em transacao desfeita (decide como o Sam, a issue fecha, os lotes saem da zona e vao
para o nucleo; um periodo de atencao nao move nada). A checagem de lotes confere a zona, a lista com
qty (1 unidade vem do primeiro lote, acima dele entra um segundo, nunca tira mais do que o lote tem) e
recusa qty 0. O glossario do "?" tem os numeros novos (daysLate, asked, take, notCovered). O smoke
confere a lista de atrasados, a zona dos lotes, a lista de separacao e a data planejada do rush.

## Etapa 11 - o dia do Sam, bloco por bloco

Fizemos um exercicio: montar a segunda-feira do Sam hora a hora com os dados reais e so deixar na
tela o que serve a um problema do enunciado, vale para hoje ou esta semana e traz o dado para agir.
O que o exercicio mostrou: os pedidos com data nesta semana estao bem; o problema sao os que ja
passaram da data e so esperam ser separados. E a semana e de umidade e de chegadas.

O que mudou:
- A Today abre no proximo dia util depois dos dados (dados de sexta, plano de segunda) com tres
  frases: o que despachar, que zona limpar antes das horas umidas e para quem ligar primeiro. Depois
  vem o dia em blocos com horario sugerido (doca, umidade, expedicao, telefone, estoque) e, ao lado,
  a semana de segunda a sexta com o link do dashboard do SCO.
- Lista de separacao do dia (`wave` no `/board`, modulo `wave.py`): pedidos com data ate o dia do
  despacho, atrasados primeiro, lotes do que vence antes, com 21 dias de validade contados do dia
  do despacho (o dia 21 em si nao serve, como no `/lots/next`). Um pedido so recebe lote se sai
  inteiro; senao diz o que falta e a proxima entrega. Sai com CSV e versao para imprimir.
- Ligacao para fornecedor (acao `chase`): o Sam registra o que o fornecedor disse e, se ele deu,
  o novo dia. O novo dia vai para a previsao da remessa no SCO; a data combinada fica, para o KPI de
  pontualidade continuar medindo a promessa. Desfazer devolve a previsao antiga (ou apaga, se nao
  havia). A remessa mostra a ultima ligacao.
- A lista de ligacoes poe primeiro o fornecedor cuja remessa atrasada traz a peca que os pedidos do
  dia esperam. Com os dados do concurso: 23 pedidos de segunda esperam Candy Canes de uma remessa
  atrasada desde 8/12, e o Cocoa Ridge vai para o topo.
- Umidade: uma linha por zona, so com os periodos que ainda valem no dia; o horario limite sai do
  inicio do periodo critico. Compras e pedidos de entregar antes ficam agrupados por item.

Conferencias: nova checagem de instalacao `ChaseCheck` (ligacao com dia novo muda a previsao e nao
a data combinada, aparece no `/board`, desfazer devolve, remessa sem previsao volta a ficar sem, 6
pedidos invalidos recusados). 7 testes pytest novos da lista de separacao (validade, dia 21, lote
sem validade, atrasado contado do dia do despacho, pedido inteiro ou nada, lote nunca acima do que
tem). Smoke confere a lista no `/board` e que o leitor nao liga.

Furos achados na auditoria e corrigidos: pedidos com data de sexta a domingo ficavam fora da lista
de segunda (eram 45); a tela quebrava ao recarregar depois de uma ligacao; remessas que vencem no
fim de semana apareciam como "no prazo" na doca; periodos umidos de sexta apareciam como "agora" no
plano de segunda.

## Etapa 12 - a Today vira a lista do dia

Quatro revisoes independentes da Etapa 11 (um teste no papel do Sam, uma pesquisa de como produtos
profissionais de armazem mostram o dia, uma leitura das telas dos outros projetos do concurso e uma
avaliacao com os criterios do concurso) disseram a mesma coisa: a Today ainda era um relatorio com
botoes no meio. O certo e uma lista do dia, uma linha por tarefa, com horario e caixa de marcar, e o
detalhe na gaveta. E os numeros brigavam entre si (pedidos atrasados apareciam com seis numeros).

O que mudou:
- Uma frase no topo, com os mesmos numeros da lista: quantos pedidos de segunda saem com o estoque,
  quantos esperam e o que destrava os outros. Com os dados do concurso: 117 de 140 saem; os outros
  23 precisam de 50 Candy Canes, e 9 remessas previstas ate segunda trazem 2.198. A mensagem certa
  nao e "ligue para o fornecedor", e "receba essas remessas na doca e os 23 saem".
- Cinco KPIs com estado (Act now, Watch, OK): pontualidade dos fornecedores (o mesmo KPI do SCO),
  pedidos prontos para o dia, estoque que nao serve para loja, zonas umidas para agir e a prova
  contra o passado (23% melhor que um palpite simples, em 16 manhas).
- A lista do dia: doca 07:30, umidade por zona no horario limite, separacao 08:00, a ligacao que
  importa 09:00 (a remessa atrasada que traz o que falta), as demais ligacoes, vencidos 14:00 e
  lotes com menos de 21 dias para a bancada de kits. Toda linha diz o objeto: lote por item,
  validade, unidades e zona; pedido de compra com item e unidades.
- Toda caixa grava. Umidade fecha a issue do SCO; a ligacao grava o novo dia na remessa do SCO; a
  baixa de vencidos aprova a baixa; doca, separacao, ligacoes e kits viram a acao nova `task`
  (quem, quando, nota), compartilhada entre aparelhos e no historico, com desfazer. O progresso
  conta tarefas feitas, nao aprovacoes.
- "Show how it works": um interruptor que poe em cada linha as etiquetas do que esta por tras
  (issue do SCO, tabela, regra da API). Desligado o Sam ve so o trabalho; o tour liga para quem
  avalia.
- Compras, pedidos de entregar antes e cortes ficam em "Needs your approval", recolhido no fim: e
  trabalho de comprador. A semana virou uma faixa compacta.
- A lista de separacao diz, para cada pedido que espera, se as remessas previstas ate o dia o
  cobrem (`onArrival` e `arrivals` no `wave`). Folha de separacao por pedido para imprimir.
- Outras telas: remessa com previsao ja passada diz "expected Dec 8, not here"; periodos umidos que
  terminam antes do dia util aparecem como "Over by Mon"; datas dos formularios viraram listas de
  dias em ingles (o campo de data seguia o idioma do navegador).

Conferencias: nova checagem de instalacao `TaskCheck` (marcar, segunda marcacao recusada, desfazer,
marcar de novo, 6 pedidos invalidos recusados). Novo teste pytest das remessas que cobrem os pedidos
em espera. Smoke confere que o leitor nao marca tarefa e que uma linha inexistente e recusada.
Teste de clique: marcar e desmarcar a separacao, o contador do menu acompanha.

Revisao da lista do dia, no mesmo dia, com build do zero (checagens de instalacao e smoke OK) e
quatro revisores de novo: um teste no papel do Sam (nota 6 de 10), um jurado (Clarity e Usability
de 5 para 7), uma comparacao com as demos dos outros projetos e uma auditoria dos numeros contra a
API e de cada gravacao. O que mudou com o que eles acharam:
- Tudo contado para o dia da tela. Lotes que vencem ate segunda vao para "Pull ... expired by
  Monday" e saem da bancada de kits; a bancada usa o mesmo corte da lista de separacao (segunda
  mais 21 dias). Atraso de fornecedor contado ate segunda. O dia novo de uma ligacao comeca na
  segunda.
- Um numero so para as entregas: "Receive 16 deliveries: 7 due Monday, 5 due Dec 11 to Dec 13, 4
  overdue", e a semana diz "16 deliveries, 9 from before". A frase diz quantas das 9 que trazem
  Candy Canes ja estao atrasadas.
- A ligacao principal nao some mais quando o dia novo passa de segunda: ela e escolhida pela data
  combinada, que nao muda, e fica marcada com quem ligou e o dia novo. Conta no progresso. Uma
  ligacao de dias atras nao conta como feita hoje.
- Umidade e baixa de vencidos nao gravam num clique: a caixa abre a gaveta, a umidade com uma nota
  sugerida e sem "Reject". Umidade fecha a issue do SCO e nao tem desfazer. "Calls" so marca depois
  de pelo menos uma ligacao registrada.
- Cada linha diz o que a caixa grava. A frase principal ficou em letra grande. O quinto KPI virou
  "Store orders past due" (127 de 140, 111 prontos); a prova contra o passado foi para o "Show how
  it works". O selo de umidade no menu usa o mesmo numero do KPI.
- Enquanto uma gravacao recarrega os dados, a tela nao aceita clique (a nota do desfazer era
  apagada quando se abria outra gaveta nesse meio tempo).
- Lista de separacao impressa por zona (doca, perimetro, miolo), com lote curto e data legivel.
  Tour mostra o passo atual. Tabela de umidade com o numero da issue. Pedidos em numero inteiro e
  com o mesmo recorte de segunda. Registro de tarefa nao aparece mais como "SCO issue".

Ajustes de produto na primeira tela, no mesmo dia. A lista da Today ficou com uma linha curta
de detalhe por tarefa (o resto abre em "Open") e a linha do que a caixa grava ficou discreta,
sem cara de link. As decisoes de compra viraram uma linha da lista as 10:00, que abre as
aprovacoes. Os KPIs deixaram o "Act now" em quatro de cinco: cada um mostra a hora da sua
primeira linha aberta, so a proxima do dia em vermelho, e uma etiqueta com a tarefa do
enunciado (Task 1 a Task 4). Acima deles, uma faixa do dashboard da Task 4 com a receita por
cesta e o link para o dashboard do SCO. A tela Stock and lots e o KPI de estoque passaram a
contar ate segunda, como a lista de separacao; a API da Task 2 segue contando da data dos
dados, como pede o enunciado, e a tela diz isso. Store orders passou a ler a mesma lista de
separacao: os 23 pedidos em espera dizem o que falta.

Segunda revisao do dia (um teste no papel do Sam e um jurado) e o que mudou com ela. O atraso de
cada entrega passou a ser contado ate segunda em todas as telas ("5 days late by Mon"), e
"overdue" ficou so para entrega que passou do dia combinado. A gaveta de vencidos mostra os 14
lotes (os 8 para baixa e os 6 que vencem ate segunda) e a linha ganhou caixa depois da baixa. O
"Next lot to pick" conta a partir de segunda, mostra a chamada real da API e a resposta em JSON;
a API aceita o nome do item, alem do codigo. Os pedidos para entregar antes seguem a mesma regra
em todas as telas. Store orders nao mostra data de saida antes de segunda e as faixas de chance
sao os tercos dos proprios pedidos (as chances ficam entre 65% e 80%, entao cortes fixos deixavam
tudo numa faixa so). A tela Humidity mostra o feed do Data Integration (quantas horas, de onde,
de quando a quando) e a categoria do limite e a mesma da Today. As etiquetas "Task 1" a "Task 4"
aparecem com "Show how it works" (o tour liga), o chip do KPI so fica "Done" quando o trabalho
que ele mede acabou, o check verde abre o registro com "Untick it", "Promise an order" nao
oferece dias passados, Suppliers abre com o KPI de pontualidade e o botao de imprimir a lista
ganhou icone e destaque.

A impressao da lista ganhou duas opcoes. A curta e a de antes: uma linha por tarefa, com a
caixa para marcar a mao. A detalhada traz, em cada tarefa, o que manusear: as entregas da doca
com PO e status, a lista de separacao por zona, os lotes a mover e a puxar em ordem de zona e
validade (o caminho no armazem), os fornecedores a ligar com cada PO atrasado e espaco para o
novo dia, as decisoes de compra com o efeito, e linhas para anotar hora e leitura de umidade.

Terceira rodada de ajustes, sobre o que a segunda revisao apontou. O menu mostra as etiquetas
Task 1 a Task 4 sem precisar do tour, History virou item proprio e o rodape tem o link para a
documentacao da API (a ferramenta "Next lot" tambem). "Late" passou a ter um sentido so: passou
do dia que o fornecedor combinou, como no KPI de pontualidade. Entrega que passou do dia
esperado mas nao do combinado aparece como "past their expected day but not late yet", e a
checagem de dados do Proof fala em "past their ETA". Os dois numeros de pedidos atrasados dizem
o que contam: 82 atrasados na sexta, 127 vencidos ate segunda, e cada tela cita o outro. A faixa
da semana conta na segunda os 6 lotes que vencem ate la. A caixa da doca abre a lista de
entregas antes de marcar. A umidade mostra o codigo da issue do SCO (HUM-...) na gaveta e no
aviso, e pode ser desmarcada: a issue volta a abrir e os lotes movidos voltam para a zona. O
"proximo" da gaveta segue a ordem da lista do dia, e as horas de feito nao mostram mais a data
do servidor. Em Store orders, pedido pronto mostra "-" na peca que falta e o KPI de pedidos da
Today abre a tabela ja filtrada nos 23 em espera. Saiu a coluna "Typical delay" (igual para
todos), o grafico de umidade tem a linha de limite de cada zona (doca 85, perimetro 65, nucleo
70), itens com $0 sairam de "Where the money expires" e o KPI de estoque aponta as linhas das
14:00 e 14:30. O KPI de pontualidade explica por que "vs requested" fica acima de "vs committed".

Quarta rodada, depois da terceira revisao (Sam 7/10; jurado Complexity 9, Clarity 7, DX 7,
Applicability 9, Usability 7). O atraso de uma entrega passou a contar para todo compromisso
anterior a segunda que ainda nao chegou: antes, so contava quando ja estava atrasada na sexta,
e o PO das Candy Canes com compromisso em 11/12 ficava fora das ligacoes. Agora sao 49 entregas
a ligar, e a manchete diz "5 of them already late". Marcar a umidade leva para a proxima linha
da lista do dia, nao para a proxima compra. Uma linha que grava na hora mostra "Undo" no aviso.
O History mostra quem desfez, quando e por que, e as horas sem a data do servidor. O KPI de
estoque do Today mostra o valor em dolar, para nao ficar um "60%" ao lado do outro "60%"; o
menos confiavel junta as duas datas; as cestas atrasadas dizem ate quando. A receita por cesta
aparece no Today. Cada tela de tarefa ganhou a linha "In SCO now" com o valor que o SCO calcula
agora para o seu KPI, e a gaveta da umidade mostra a recomendacao da analise de issue do SCO.
Para ler esse valor, o app usa a consulta que a propria API de KPI do SCO monta: o metodo
GetKpiValue escreve um dump do %request na resposta (rascunho de bug 05). Ao ligar a analise na
tela, apareceu um erro nosso: a arvore de decisao comparava "Critical" com "critical" e mandava
toda umidade para "watch"; o check repetia a mesma comparacao. Corrigido nos dois, e o check
agora falha se houver periodo critico sem nenhuma analise "protect". O painel do SCO tem nomes
legiveis (Due this week, 21 days or less, Perimeter), vermelho para o que pede acao e verde para
o que esta bem, e nao pede mais uma imagem inexistente. "Start the demo day over" desfaz tudo o
que pode ser desfeito, para quem chega ver o dia do comeco.

Quinta rodada, depois da quarta revisao (Sam 7/10; jurado 9/7/7/9/7). Os numeros falam a mesma
lingua: a manchete e a doca dizem "late by Monday", o KPI de pedidos vencidos diz "due before
Monday" e quantos ja podem ser separados, e o fornecedor menos confiavel e o mesmo no Today e em
Suppliers. O card de estoque conta lotes (a puxar e para a bancada de kits), com o valor em
dolar e a parte das unidades. A doca recebe entrega a entrega: cada linha tem "Here", que grava
"Delivery from <fornecedor> (PO ...) received" no History, sem precisar esperar o caminhao todo.
O pedido de loja tem filtros com nomes de trabalho (Ships Mon, Waits for stock, Late on Fri). A
gaveta do fornecedor diz quando o SCO nao tem contato nem telefone. A impressao do dia funciona
mesmo com bloqueador de pop-up (cai para um iframe). O texto da acao de umidade explica por que
fechar as portas da doca, e as analises do SCO foram refeitas com o texto novo. O Today mostra
a receita de todas as cestas e uma imagem do painel do SCO, com o link para abri-lo ao vivo.
Achado da rodada: o History era montado antes da lista de entregas existir, e a tela quebrava
ao abrir; a ordem foi corrigida.

Sexta rodada, depois da quinta revisao (Sam 6/10; jurado 9/7/7/9/7). Receber agora conta: uma
entrega marcada "Here" (ou a doca inteira) cobre os pedidos em espera na ordem da lista, a
manchete e o card passam a dizer quantos saem com o que ja chegou, e a doca continua mostrando
todas as entregas da manha. A umidade fala os dois limites (vigiar e agir) no app e na issue do
SCO, e as horas de cada periodo dizem acima de qual limite contam. O fornecedor menos confiavel
diz sobre quantas entregas e quem tem mais atrasos agora. O simulador mostra o dia de pedir e,
embaixo, o ultimo dia seguro, igual ao texto. Aprovar o write-off leva para a linha seguinte do
dia e o aviso conta uma decisao. Compra nao cita mais fornecedor cujo prazo ja passou. O
historico de cada linha diz o que aconteceu em cada passo, e "feito" mostra o dia em que foi
salvo quando nao e o dia do plano. O painel do SCO passou a usar as cores definidas (o viewer
procura o override pela subtypeClass do widget, que nao era preenchida) e a imagem no Today foi
refeita em ingles. Nome de KPI, cubo e o detalhe do asOf ficam em "Show how it works". Achado:
a issue de umidade marcava "Checked" mesmo depois de desfeita.

Setima rodada, depois da sexta revisao (Sam 7/10; jurado 9/7/7/9/7). Receber vale para todas as
telas: uma entrega marcada "Here" deixa de contar como atrasada ou esperada em Suppliers, e os
pedidos que ela cobre entram na lista de separacao do dia, entao Today, a gaveta do pick e
Store orders contam o mesmo. O "Here" se desfaz com um clique, e "All received" guarda no
History os fornecedores e POs recebidos. O card de estoque mostra a metrica do enunciado no
numero grande (% das unidades que nao vao para loja). A umidade mostra as horas para vigiar e
para agir lado a lado, e o card diz que as zonas a agir sao as de segunda. Um lote que vence ate
o dia da tela vai para o descarte, nao para a lista da zona umida. Como todo votante entra com o
mesmo usuario, o Today avisa quando ha decisoes feitas em outro navegador e oferece recomecar o
dia. O tour de 2 minutos voltou: ao esconder, ficava escondido para sempre. Agora toda visita
nova abre com a barra do tour; esconder vale so para a aba aberta, e o rodape tem o link para
reabrir.

Revisao da rodada 7 (Sam 7/10; jurado 9, 7, 7, 9, 7) e correcao dos numeros que nao batiam.
O surto de umidade conta os mesmos lotes em toda tela: os que vencem ate segunda vao para a
baixa e o painel diz quantos sao. O valor do card de estoque diz que e estoque a custo, e o card
de pedidos vencidos cita o 82 do KPI do SCO na sexta ao lado do 127 de segunda. As horas saem no
relogio de quem le, num formato so ("21:06", "yesterday 23:53"), em vez do relogio do servidor.
A linha de baixa diz que os lotes baixados no SCO continuam na prateleira para puxar. O filtro
de peca faltando some quando o pedido ja esta na lista de separacao. Datas de outro ano mostram
o ano (um lote "Dec 5" do ano que vem nao parece vencido). A entrega recebida entra na lista de
separacao como linha da doca, com o PO. A marcacao de umidade guarda o que a previsao mediu, nao
repete a acao. A API /lots/next continua contando os dias a partir do dia dos dados quando o
asOf nao vem; a tela pede o dia de embarque e mostra a URL com o asOf.
Depois, o resto dos numeros que nao batiam. GET /lots/next sem asOf continua contando da sexta
(a regra da tarefa), mas devolve tambem o dia de embarque (shipDay) e, em cada lote, os dias que
restam nesse dia (daysLeftOnShipDay), o numero que o app mostra. A gaveta do painel do SCO diz
que o "Late" dele conta no dia dos dados e o Today conta ate o dia de embarque. A tela Suppliers
diz que os tres "piores" respondem a tres perguntas: promessa, atraso de agora e cestas perdidas.
O check das explicacoes voltou a passar: faltava explicar raw e base dos KPIs do SCO.

Revisao da rodada 8: Sam 8/10 (subiu de 7); jurado 9, 7, 7, 9, 7, com as 9 correcoes conferidas.
Corrigidos os restos: so a entrega recebida leva "PO" na lista de separacao (um lote que ja estava
na zona da doca levava o prefixo por engano); a contagem de lotes da linha do Today inclui a linha
da doca, igual a gaveta; a decisao de umidade tem como titulo a acao, nao a medicao; o History diz
que as horas sao do relogio de quem le; filtro sem opcoes nao aparece; o aviso de outro navegador
diz que tipo de decisao foi feita (baixa de lote, tique, ligacao); e GET /lots/next sem asOf marca
em cada lote se ele passa na regra dos 21 dias no dia de embarque (okOnShipDay).

Pontos que seguravam a nota do jurado. A faixa de receita por cesta no Today virou uma linha com o
total e a cesta do topo, que abre ao clicar: a lista do dia sobe na tela. A imagem do painel do SCO
abre em tela cheia na propria pagina ao clicar. A Humidity prova o Data Integration: o card do feed
diz a production do SCO, se esta rodando, os tres passos (servico de arquivo, transformacao,
processo), quantas mensagens passaram (uma por hora de leitura), a ultima e quantas deram erro; o
/health traz o mesmo em weather.pipeline. A leitura "atual" de cada zona e a ultima hora do dia
dos dados, nao a primeira.

Revisao da rodada 9: Sam 8,5/10; jurado 9, 8, 7, 9, 8 (Clarity e Usability subiram de 7 para 8).
A prova do Data Integration mostrava "0 messages": o log de mensagens da production pede um
privilegio que os usuarios da demo nao tem, e o app escondia o erro. Agora a contagem e lida ao vivo
quando o usuario pode e, se nao, vem do retrato que a avaliacao de umidade grava depois de cada
carga do clima; sem nenhum dos dois, a tela diz que a contagem ainda nao esta disponivel, nunca 0.
GET /lots/next sem asOf devolve tambem lotOnShipDay, o primeiro lote que passa na regra no dia de
embarque. Cada compra diz na linha por que e preciso e, se o fornecedor esta atrasado, que a data
ja conta com isso; a linha ganhou o botao Why. O aviso de demo compartilhada diz "by another voter
or by you" e nomeia cada decisao no singular ou no plural ("1 delivery received"). As horas leem
"yesterday at 22:34". Entrega recebida mostra o dia do recebimento, nao a data antiga.
Bug achado no caminho: uma nova avaliacao de umidade com lotes movidos apaga o surto que os
movimentou, e o desfazer procurava a zona nesse surto e deixava os lotes no miolo. O desfazer agora
le a zona do codigo da issue (HUM-<zona>-...). Os lotes que ficaram presos voltaram para a doca.

Revisao da rodada 10: Sam 9/10; jurado 9, 8, 8, 9, 8 (DX subiu para 8 com o /health honesto e o
lotOnShipDay). Corrigido em seguida, so no navegador: a linha da doca soma atrasadas, devidas e ja
recebidas igual ao titulo (uma entrega atrasada recebida contava como devida); duas compras do mesmo
item dizem que cobrem a falta juntas, cada uma citando a outra; a gaveta da compra comeca a
cobertura no dia em que ela chega e diz que as cestas antes disso saem quando ela chegar; a compra
vence "Mon 10:00", nao "Today"; o card do pipeline diz quando a contagem foi feita; o History mostra
"the demo reset" no lugar da conta tecnica e "yesterday at" tambem na coluna When; o aviso
compartilhado fala "by someone else or by you" e fecha num parentese so.

O que faltava e dava para fazer sem depender de ninguem. As senhas deixaram de ser argumentos de
build e viraram secrets do BuildKit: o instalador le as duas so durante a montagem, e nada fica na
imagem nem no historico dela (conferido com docker history). A tarefa diaria pode recomecar o dia
da demo antes de tudo, para a demo online: desfaz as decisoes, devolve os lotes as zonas e so
entao le o clima de novo. Fica desligado por padrao, para quem roda o Docker na propria maquina nao
perder o que decidiu; liga com BasketOdds.Config.SetDemoReset(1). O check de desfazer ganhou o caso
do surto apagado com lotes movidos, e o "deliver sooner" diz na linha por que vale a ligacao.
Telefone do fornecedor: os dados do concurso nao tem contato nem telefone (6 fornecedores e 3
transportadoras, todos vazios), entao nao inventamos; a tela continua dizendo que o SCO nao tem.
Build do zero com todos os checks e o smoke OK.

Revisao da rodada 11: Sam 8,5/10; jurado 9, 8, 8, 9, 8. Os dois acharam o mesmo bug: o motivo de
uma compra citava as compras do mesmo item de outro dia (pedidos de 8 de janeiro) e parecia citar
a si mesma. Agora cita so as do mesmo dia de pedido. A gaveta da doca passou a usar a mesma conta
da linha de Today (atrasadas, devidas e ja aqui). O "deliver sooner" mostra cestas inteiras e diz
que data pedir ao fornecedor: o dia de embarque do pedido ou, num caminhao ja atrasado, o primeiro
dia util. O texto tecnico do pipeline no card do clima ficou dentro de um "details". O motivo das
compras em Today encurtou; o atraso do fornecedor foi para a gaveta.

Login do jurado. Antes era preciso criar um .env com duas senhas, e o build recusava os exemplos.
Agora nenhum arquivo e necessario: os usuarios de demo (sam e viewer) recebem a senha publica
holiday-demo, e a tela de login mostra as duas contas; um clique preenche usuario e senha. A senha
e publica de proposito, porque esses usuarios existem para o visitante e nao entram no Management
Portal. Os usuarios de administracao ganham uma senha aleatoria, gravada em admin-password.txt na
pasta do app (fora da pasta servida; le com docker exec); a SYS de fabrica continua sem sobreviver.
Quem quiser senhas proprias ainda usa o .env. O instalador grava o demo.json que a tela le, so
quando cria os usuarios de demo. Testado num build sem .env: login de sam com holiday-demo, SYS
recusada (401), a senha aleatoria funciona e o arquivo dela nao e servido (404). O build normal,
com .env, passou com todos os checks e o smoke.
Nao mudamos o campo lot da API para o dia de embarque, como o jurado sugeriu: a Tarefa 2 pede o
lote de hoje, e o lote do dia de embarque ja sai em lotOnShipDay.

Revisao da rodada 12: Sam 9/10; jurado 9, 8, 8, 9, 8. O jurado achou uma falha no login de um
clique: com uma senha propria no .env, o demo.json publicava essa senha sem login. Agora a tela so
oferece as contas quando a senha de demo e a publica (holiday-demo) ou quando BO_DEMO_PUBLIC=1 (para
uma demo online, de proposito); fora disso o instalador apaga o demo.json antigo. Testado: com
senha propria o demo.json da 404; sem .env a caixa aparece e o sam entra. Os dois revisores
estranharam o "deliver sooner" que pedia a mesma data do pedido: quando a entrega ainda nao esta
atrasada, a linha diz "Make sure ... ships by Dec 23 (expected late)", e a gaveta explica que as
simulacoes usam os prazos do historico do fornecedor, que podem passar da data do pedido. Compra
dividida entre dois fornecedores diz "the order is split". Campos do login com o estilo do app e
sem o espaco antes da virgula. No celular as tabelas rolam para o lado em vez de quebrar uma
palavra por linha. O README pede para manter as portas em 127.0.0.1 (o login e HTTP Basic sem TLS).
Ficam como estao: telefone do fornecedor (os dados do concurso nao tem) e os nomes dos
fornecedores e itens, que sao os do dataset.

Do estudo dos concorrentes de 11/12, tres itens entraram, feitos do nosso jeito. A analise de issue
do SCO passou a gravar as opcoes que pesou, na tabela do proprio SCO para isso (ActionScenario,
ligada a analise pela lista scenarios), com a opcao 0 sendo nao fazer nada. Cada opcao leva o
custo em dolar, as cestas ainda atrasadas depois dela e a viabilidade; num fornecedor, a
viabilidade e a parcela das entregas dele que chegaram ate o dia combinado. Exemplo de uma issue
de atraso: nao fazer nada, 121 cestas atrasadas (cerca de US$ 6.114); cobrar a data, 40 atrasadas,
custo zero, viabilidade 62, recomendada; comprar pelo plano de compra, US$ 34.622. O check da
analise confere que toda analise lista as opcoes, numeradas a partir de 0, com uma so recomendada
e igual a recomendacao esperada; uma analise antiga sem opcoes e pedida de novo. Resultado: 14
issues, 42 opcoes. As linhas de decisao do Today mostram o valor em dolar das cestas (cestas vezes
US$ 50,53, a cesta media dos pedidos de loja em aberto, o mesmo valor que a analise usa), sem mudar
a ordem da lista. O README ganhou a porta alternativa para quem ja tem um IRIS na 52773.
Ficaram de fora, com motivo: recolher o tour (o padrao e a barra a mostra), levar a receita para o
"Show how it works" (e item da Tarefa 4) e mexer nos dois "60%" (sao metricas diferentes, com
rotulos diferentes).

Revisao da rodada 13: Sam 7/10 (dois bugs); jurado 9, 8, 8, 9, 8, com os numeros das opcoes no
SCO em duvida. Corrigido:
- Opcoes da analise com numeros comparaveis. O ganho de cobrar a data nunca e negativo (abaixo de
  uma cesta e ruido da simulacao, e a opcao diz "no measurable gain"). Comprar pelo plano usa so as
  compras desta semana (pedido ate segunda) e diz quantas cestas ainda atrasam: as unidades que
  vencem antes de a compra chegar, divididas pela quantidade da peca por cesta na BOM. Nao fazer
  nada tem custo: a receita das cestas atrasadas, ou, na umidade, o valor a custo do estoque exposto
  (em jogo, nao perda certa). Nomes de fornecedor e item no lugar dos codigos. O check confere que
  nenhuma opcao deixa mais cestas atrasadas que nao fazer nada, que a recomendada de fornecedor
  diz quantas atrasam, que nenhum texto sai como "+-8" e que toda opcao tem custo. Exemplo: nao
  fazer nada, 120 cestas atrasadas, US$ 6.064; comprar as 2 compras da semana, US$ 17.443, 17
  cestas ainda atrasadas, recomendada.
- O app e o SCO usam a mesma conta em dolar: cestas inteiras vezes US$ 50,53.
- History ficava em branco depois de um pedido prometido (a coluna When lia a data da decisao, que
  o pedido nao tem). Bug introduzido na rodada 10.
- Pedido prometido e cancelado continuava na receita; a receita ignora pedidos cancelados.
- O simulador de promessa dizia "order on Dec 12" para quem esta na segunda 14: as datas de pedido
  usam o dia do Sam. O painel diz que a chance com as compras e conferida de novo contra todos os
  pedidos aceitos e pode diferir da estimativa da pagina.
- demo.json sempre existe ({"users": []} sem contas publicas), entao a tela de login nao da 404.
- README: as opcoes ficam numa classe interna do SCO, que pode mudar numa versao nova.

Revisao completa, de ponta a ponta (rodada 14): Sam 8,5/10, o dia inteiro fecha em 10 de 10 linhas
e os numeros batem entre as telas; jurado 9, 7, 8, 9, 8 (Clarity caiu porque leu o README, com
imagem e roteiro antigos). Corrigido:
- SCO: na umidade, o estoque so conta como em jogo acima do limite de agir, e a opcao recomendada
  nunca custa mais que outra (um surto so de atencao recomendava a opcao mais cara). Datas como
  "Wed Dec 23" e nomes no lugar dos codigos, tambem na descricao das issues de fornecedor e nas
  notas da promessa. A opcao de nao fazer nada diz quantos lotes vencem ate segunda e vao para a
  baixa (o app lista 60, o SCO 63). A compra igual em varias issues diz que e a mesma. O check
  confere o custo contra o estoque exposto que ele mesmo le, recusa datas ISO e recomendacao mais
  cara na umidade.
- History em ordem de hora real (a promessa usava outro formato), todas as linhas de uma vez, e
  depois de um 409 le de novo os dados em vez de ficar com o status velho.
- Cortes de compra so em linhas cujo dia de embarque ainda nao passou.
- O tour devolve o "Show how it works" ao que era. O card de vencidos diz "14 pulled" depois da
  retirada, a faixa da semana diz "all here" depois de receber tudo, Purchases diz quantas compras
  foram aprovadas desde o plano da manha.
- Smoke confere o demo.json. README: roteiro de 2 minutos da tela atual, contagens do smoke e a
  versao do Compose testada.
No servidor: simulacao nova (6 cortes), 10 checks e smoke OK, 14 issues e 42 opcoes.

Build do zero da rodada 14: a primeira tentativa parou dentro do instalador. O check das analises
pedia de novo toda analise sem opcoes, inclusive as que o SCO ainda estava rodando numa instalacao
nova, e o SCO recusa (400). Agora so pede de novo a analise terminada sem opcoes. O script de build
passou a parar quando o build falha, em vez de seguir com a imagem velha. Segunda tentativa: tudo
verde. As tres imagens do README foram refeitas com a tela atual (Today, simulador, umidade com a
zona aberta).

Rodada 15: Sam 8,5/10, o dia inteiro fecha e os numeros batem entre as telas; jurado 9, 8, 8, 9, 8
(Clarity voltou a 8 com as imagens novas). Corrigido:
- Simulador: depois de aprovar as compras da manha, a pagina dizia "compre para 332 cestas" e o
  painel dizia "nao precisa". A conta da pagina nao enxerga as compras aprovadas; agora, quando o
  servidor diz que a encomenda fecha sem comprar, a pagina segue o servidor.
- Cancelar uma promessa cancela as compras aprovadas junto com ela, cada uma com sua linha no
  historico. O check de promessas confere isso e passou a contar so as encomendas que ele mesmo
  escreve (as do Sam ficavam e quebravam a conta).
- Cortes so em linhas que embarcam a partir do proximo dia util: as de sabado e domingo nao dao
  mais tempo de ligar.
- A issue de umidade no SCO diz quantos lotes vao antes para a baixa (o SCO conta 63, o app lista
  60). Texto das opcoes: "1 of them expires", e o ganho de segurar a data vale "if the supplier
  keeps the date".
- Login: o formulario envia por POST se o script ainda nao carregou, entao a senha nunca vai na URL.
- README: cada tarefa diz onde aparece no app; a tarefa 4 cita o KPI StockNotStoreReady.
Ficam: telefone do fornecedor (o SCO nao tem); o reset do dia nao desfaz promessas.


Depois da rodada 15: recomecar o dia cancela tambem as promessas abertas (com as compras delas), e
a linha das 10:00 abre a primeira decisao de compra. Conferido no navegador pelo Sam: simulador,
cancelamento, 10:00 e recomeco OK. Os cortes so mudam numa corrida nova: com ela, caem de 6 para 3
linhas, nenhuma antes de segunda.

Rodada 16: Sam 9/10, jurado 9, 8, 8, 9, 8. Corrigido: as issues de acao no SCO (comprar, cortar,
pedir antes, descartar) usam nomes e dias legiveis; a tabela de pecas e o grafico do simulador
seguem a resposta do servidor, que conta as compras aprovadas no dia (o grafico avisa que as curvas
sao da manha); o botao de login espera o script carregar; o aviso de conflito ao aprovar duas vezes
nao some mais; a aba de promessas conta so as abertas; "goes to the write-off". As analises
duplicadas no SCO so somem num build do zero.

Build do zero depois da rodada 16: container saudavel, smoke OK, nenhum segredo na imagem. O SCO
ficou com 14 analises para 14 issues, todas com o texto novo.

## Motor de atrasos refeito

O backtest mostrava um defeito nosso: quando o motor dizia 96%, acontecia 77%. Em vez de por um teto,
fomos atras da causa nos dados. O motor somava um atraso antigo ao ETA, mas a viagem leva perto de
tres dias qualquer que seja o ETA: prazo de 1 dia e cumprido em 21% das vezes, prazo de 6 dias em 99%.
- `travel.py`: a chegada agora sai dos dias de viagem do fornecedor, contados do embarque. Os caminhoes
  que ainda nao chegaram entram como "pelo menos tantos dias" (Kaplan-Meier); sem eles a viagem
  parece mais curta do que e. ETA dado numa ligacao, ou mudado pela tempestade, vale no lugar.
- Backtest, mesmas 3.092 perguntas: Brier de 0,207 para 0,180. Quando diz 99%, acontece 96%. Duas
  reguas novas: a pontualidade de cada fornecedor (0,269) e o melhor numero unico, que so se sabe
  depois (0,243). Fica dito no README que mudamos o motor depois de ver essas mesmas 16 manhas.
- Erro que quase passou: a simulacao do dia seguia no modelo antigo, porque o SCO grava "Delivered" e
  o codigo comparava com "DELIVERED". Todas as checagens passavam; so apareceu ao comparar a saida de
  antes e depois, identica. Nasceu o TravelCheck, que reprova o build se um embarque nao usar os
  tempos de viagem, ou se uma ligacao ou a tempestade forem ignoradas.
- O smoke pegou outro: o usuario do app nao tinha permissao na funcao SQL nova.
- Today ganhou uma segunda linha: a temporada com e sem as compras, e quanto as chances acertaram.
- README abre com as respostas. A regra dos 21 dias estava escrita de dois jeitos; o codigo sempre
  pediu mais de 21 dias. Workflow de instalacao limpa em `.github/workflows/ci.yml`.

Pacote IPM conferido de novo com a versao atual, num SCO Community limpo, sem nada do app: IPM em
%SYS mapeado para SC, depois zpm "load". Todas as fases com SUCCESS, CHECK: OK, e a API sem senha
responde 401. Com poucos processadores a instalacao leva perto de 10 minutos; o guia passou a dar a
faixa de 3 a 10. No README, a linha das APIs do SCO chamadas de dentro do IRIS ficou precisa: gravar
KPI ou issue pede um %response, e ler o valor de um KPI pede um %request.

Dois achados ao gravar o video. Na promessa, o cartao "Without buying anything" dizia "Safe: 952"
para 3.000 cestas, mas com a compra aprovada mais cedo o numero seguro era 2.182: o cartao usava a
conta da manha e nao a resposta da API, que ja conta as compras aprovadas. Agora usa a da API. Na
analise de issue do SCO, a recomendacao tem 128 caracteres e a de umidade era cortada no meio da
palavra ("from Mon Dec 1"). Agora tira o aparte entre parenteses, depois fica com frases inteiras e,
so em ultimo caso, com palavras inteiras e reticencias. O AnalysisCheck espera o mesmo texto.

## 14/12/2026 (segunda) - A escolha do Sam acontece dentro do SCO

Ate aqui a analise do SCO recomendava e parava: o Sam lia as opcoes e decidia em outra tela. Agora a
analise espera. O issue e a analise ficam no estado "workflow" do proprio SCO, uma tarefa entra na caixa
de workflow do IRIS, e quando o Sam escolhe a analise acorda, faz o que foi escolhido e o SCO fecha o issue.
- Opcoes de fornecedor: segurar a data (pedido aprovado), comprar pelo plano (compras da semana, uma vez
  so, mesmo com varios issues da mesma peca) ou nada (recusa com motivo). De umidade: proteger os lotes,
  vigiar, nada. Desfazer reabre o issue e pede outra analise, com os numeros daquele momento.
- Pedido prometido em risco continua na tela dele: a decisao la e outro dia ou outra quantidade, que nao
  cabe em um botao. A analise dele recomenda e nao espera.
- A pausa de 5 segundos entre a escolha e a acao e do SCO. A tela diz isso em vez de parecer travada.

### O que deu errado no caminho

- O usuario do app levava erro 500 ao escolher: o SCO le a tabela de tarefas do workflow com o usuario
  logado. Um GRANT SELECT so nela resolveu.
- Depois de desfazer, as opcoes demoravam: a fila de analises do SCO roda de 30 em 30 segundos. O
  instalador passou para 5.
- Quando a analise passa a esperar, o SCO copia a severidade dela para o issue. A nossa vinha vazia e
  apagava a do issue, sem erro nenhum. So o build do zero pegou: a checagem das explicacoes reclamou que
  "severity" nao aparecia mais em resposta nenhuma. Agora a analise le do issue antes e o AnalysisCheck
  confere depois.
- Uma escolha recusada ficava no historico como se fosse decisao. Agora nao fica.

### Os caminhoes que o historico nao explica

Revisando a nossa propria primeira frase: nenhuma entrega do historico levou mais de 7 dias, e no dia 11
doze caminhoes ja estavam ha mais tempo que isso na estrada. O motor so tinha um dia possivel para eles,
"agora", entao os mais atrasados viravam os mais certos. Um deles e o da Cocoa Ridge, da frase de abertura.
- Agora a viagem deles recomeca: sao sorteados como se saissem de novo naquele dia. O da Cocoa Ridge foi de
  100% para 66%. A chance de algum dos nove chegar ate segunda segue acima de 99%, mesmo contando so o
  melhor de cada fornecedor.
- Backtest: Brier igual (0,180), e a faixa de cima ficou calibrada: dizia 99% e acontecia 96%; agora diz
  96% e acontece 97%. Temporada: 5.410 e 9.518 cestas (eram 5.415 e 9.540), dez compras, US$ 79.936.
- No mesmo passo: a rodada da manha parava ao abrir issue para uma compra aprovada que ainda nao existe no
  SCO; e uma resposta mandada direto ao SCO, sem dizer quem respondeu, agora e recusada.
- A checagem nova dessa recusa achou dois defeitos nossos: depois de uma escolha que falhava, as opcoes nao
  voltavam (o erro se perdia no caminho), e um issue que uma rodada fechava por falta de risco nao reabria
  quando o risco voltava. Os dois corrigidos.

### A primeira frase e os numeros citados

A Today abria com o que esta pronto. O Sam precisa antes do que falta: "23 de 140 pedidos esperam 50
Candy Canes", para quem ligar e a chance de chegar ate segunda. A chance junta os caminhoes que trazem a
peca: basta um, entao so falha se todos falharem.
- NumbersCheck: os numeros que o README, os artigos e o video citam ficam numa lista, e o build reprova
  se algum mudar. Com decisoes ja tomadas no dia a checagem avisa e nao roda, porque os numeros mudam.
- Ficou dito na tela que "Here" registra a chegada e nao muda o estoque no SCO, que o backtest mede
  entregas e nao pedidos inteiros, e que a conta usa o dia prometido, nao o dia pedido.
- README foi de 2.800 para cerca de 1.300 palavras; regras, limites e achados do SCO foram para DETAILS.md.

### O app contradizia a si mesmo

Lendo a tela como um jurado: na mesma gaveta, "se pular, 83 cestas atrasam" e "nao fazer nada: 131 atrasam".
As duas contas estavam certas; a frase e que dizia outra coisa. Relemos as oito telas e 83 gavetas procurando o
mesmo padrao e achamos mais de quinze. Causa: cada checagem comparava um numero com o banco, nenhuma comparava
duas frases do app entre si.
- Numero errado na origem: linhas de compra ja no caminhao fora da conta (509 no total, 184 em 110 entregas);
  receita aberta contava cestas ja enviadas (US$ 46,3 mil, era 51,4); "recebido por completo" eram 48 linhas
  ainda na estrada; lotes do clima contavam os que vao para a baixa; a compra dividida citava o proprio
  fornecedor como alternativa; o valor medio da cesta era um na tela e outro no SCO.
- Frase que nao era a conta: "como se o fornecedor fosse sempre pontual" e a entrega que cada cesta atrasada
  esperava; "ultima leitura" e uma estimativa.
- Cancelar agora desfaz tudo se parar no meio; antes podia ficar pela metade.
- Backtest da pergunta da primeira frase, com os caminhoes vencidos: ao menos uma entrega da peca chegou em
  224 de 224 casos; um caminhao sozinho, dado como 90% ou mais, chegou em 89%. As duas coisas estao na tela.
- AgreeCheck: o mesmo fato dito em dois lugares tem de ser o mesmo numero, ou o build reprova.

### O dia inteiro em sequencia

O botao Start do topo sumiu em 09/12, quando a Today virou a lista do dia, e so umidade e baixa levavam a
proxima linha. Agora toda linha leva.
- Start (ou Continue) abre a primeira linha aberta; cada gaveta termina em "... and next" e traz "Skip to",
  com a hora e o nome do que vem. A ordem e a da lista: pela hora, com o prazo de umidade antes no empate.
  O que foi pulado volta depois da ultima linha.
- Uma linha so acaba quando nao tem mais nada: a baixa dos vencidos volta para retirar os que vencem ate
  segunda, as ligacoes seguem no mesmo fornecedor, as compras vao de decisao em decisao.
- A lista de separacao ganhou o botao de marcar dentro da gaveta; antes so dava para marcar por fora.
- Testado clicando: 10 linhas, 27 passos, ate "Every line of the day is done".
- Duas pessoas decidindo a mesma coisa ao mesmo tempo: a segunda agora espera e recebe "Already decided".
  Antes a conferencia vinha antes da gravacao, sem trava. Testado com seis aprovacoes simultaneas: uma entra.
- O cartao de pedidos vencidos tinha tres contagens; ficou com duas, e diz que uma faz parte da outra
  (127 ate segunda, 82 deles ja atrasados na sexta, a conta do KPI do SCO).
- O "Here" da doca agora recebe a entrega no SCO: o embarque vira Delivered e cada linha vira um lote no
  estoque, pela API de dados do proprio SCO. Antes so contava dentro do aplicativo. A validade sugerida e a
  do lote mais novo do item, e da para trocar pela da etiqueta. Desfazer tira os lotes; se ja sairam
  unidades deles, recusa.
- Os numeros da temporada continuam no dia dos dados e contam o recebido na rodada da manha seguinte.
- A falta da primeira frase (50 Candy Canes) virou um issue do SCO com opcoes: ligar primeiro, comprar
  uma reserva ou nao fazer nada. Receber a entrega fecha o issue; desfazer abre de novo.
- Defeito achado no caminho: a lista do que ja foi escolhido usava uma palavra reservada do SQL e falhava
  calada, entao a escolha sumia da tela. Agora consulta que falha aparece como erro.
- Outro: a tela dizia que o SCO tinha executado mesmo quando ele ainda nao tinha respondido. Agora diz isso.
- O cartao da falta se contradizia: "ligar" prometia 0 cestas atrasadas ao lado de 66% de chance do caminhao, e
  "nao fazer nada" dizia 42 ao lado de mais de 99%. Agora toda opcao usa a mesma conta: as cestas que esperam
  vezes a chance de a peca nao chegar. Ligar continua recomendado porque nao custa e diz qual caminhao esperar.
- Aprovar uma compra agora cria a ordem de compra no SCO, com o codigo da decisao. Antes a tela pedia para
  fazer a ordem a mao. Conta uma vez so: pela aprovacao no dia, pela ordem a partir da manha seguinte.

Oitava rodada do juri, isolada de verdade (14/12, noite): tres jurados em processos separados, cada um preso
a propria pasta, sem regras, memorias nem configuracoes, nomes trocados por letras e apagados nas imagens.
Empate em segundo com Freshhold (87,0), atras do BasketLoop (89,5). Relatorio fora do repositorio.
O que fizemos com o que eles acharam:

- "Mais de 99%" supoe caminhoes independentes. Fomos medir antes de mudar: dois caminhoes do mesmo
  fornecedor perderam o dia juntos em 6,1% dos pares, dois de fornecedores diferentes em 6,2%. Nao atrasam
  juntos nestes dados, entao o modelo fica e a prova vai para o README e para a tela Proof. Achamos de
  passagem um defeito real: a simulacao sorteava cada peca do mesmo caminhao num dia diferente. Agora um
  caminhao tem um sorteio so, e todas as pecas dele chegam no mesmo dia.
- Os 224 de 224 nao tem nenhum caso negativo: dizemos isso ao lado do numero, e a ressalva de que o motor
  foi ajustado nessas mesmas manhas foi para antes dos numeros.
- Nenhum KPI abria issue. Agora o KPI LateDeliveries (entregas embarcadas, passadas do dia combinado, nao
  recebidas) tem issueKpi ligado: o proprio SCO abre um issue por entrega (22). Ligar ou receber fecha o
  issue com a nota; desfazer reabre. O SCO exige uma listing no cubo, senao a tarefa de issues de todos
  os KPIs para; e um issue fechado nao volta.
- GET /lots/next sem asOf misturava sexta e segunda. Agora escolhe pelo dia do embarque e diz de que dia e
  o estoque (stockAsOf).
- As duas datas ficaram explicadas num paragrafo so no README, e o painel da tarefa 4 aponta o link do app.
- Dois tropecos no caminho: uma leitura de issue do SCO falhou uma vez porque a API consulta o processo da
  analise; agora o app le o issue direto da tabela. E uma checagem rodava antes de o SCO oferecer as opcoes
  de novo; agora espera.

Nona rodada do juri, extremamente as cegas (15/12): 11 apps, mesma data em todos os arquivos. Segundo com 89,1,
a 0,7 do BasketLoop. O que mudamos:

- O painel do SCO no app era uma foto. Agora GET /dashboard abre o painel salvo no IRIS BI e roda a consulta do
  pivot de cada widget na hora: os mesmos numeros do SCO. Um tropeco: o IRIS BI dava o nome da coluna %COUNT na
  lingua do navegador ("contagem"); a API agora fixa a lingua da sessao em ingles.
- "over 99%" saiu da manchete: os 224 casos nao separam 99% de 90%. A frase agora diz o que foi medido: em 224
  casos passados com varios caminhoes, um sempre chegou.
- O jurado achou que a senha publica da demo abre o app para qualquer um. As portas ja escutam so em
  127.0.0.1; isso agora esta dito no README e no instalador.
- Analise esperando o Sam num issue fechado: o SCO ja encerra sozinho (12 de 27 analises terminadas, nenhuma
  orfa). Ficou uma varredura de manha que usa o terminateWorkflow do proprio SCO, testada forcando um orfao, e
  uma checagem no build. Achamos de passagem que a analise guarda o ID do issue, nao o uid.
- Lote de 21 dias exatos: os organizadores disseram que as duas leituras valem. Mantivemos a mais rigida e
  citamos a resposta.

Scenario Analysis do SCO na falta de peca (15/12, noite). O SCO tem um modulo de "e se": cada opcao vira uma
regra que muda um retrato (snapshot) dos dados dele, e regras de impacto medem cada retrato. Faltava no app.

- As tres opcoes da falta (nao fazer nada, ligar para o fornecedor, comprar reserva) viraram regras do SCO.
  Ligar muda o ETA do caminhao para o dia de embarque; comprar cria um pedido de compra. Tudo so no retrato.
- Quatro impactos: unidades no cais ate o dia pelos ETAs, quanto falta, US$ de compra nova e passos para o
  Sam. A recomendacao e uma regra de negocio do IRIS: menos falta, depois menos dinheiro, depois menos passos.
- A pergunta e outra que a das chances: "se toda data do SCO se cumprir". A tela mostra as duas separadas.
- Quando o Sam escolhe, a rodada e resolvida com o retrato da opcao; conferimos que nada do retrato chega
  nas tabelas reais. A tarefa de limpeza de retratos do SCO existe mas nao vem agendada: agendamos.
- Tropecos: nome de regra so aceita letras e numeros; atualizar o modelo exige regra, componente e modelo
  nessa ordem; e um 3 * 3600 + 15 * 60 que o ObjectScript leu da esquerda para a direita (deu 648.900 s).
- Checagem no build: "nao fazer nada" conta as mesmas unidades que uma contagem direta nas tabelas reais.

## Juri da decima rodada e as correcoes (16/12, noite)

Juri isolado com os 11 apps novos: segundo lugar, 0,4 ponto atras do primeiro. Os tres jurados disseram a
mesma coisa do backtest: nao e cego, porque o motor foi ajustado olhando as mesmas manhas, e 224 de 224 sem
nenhuma falha nao limita nada. Corrigido assim:

- Teste fora da amostra (`held_out` em backtest.py): os tempos de viagem e as taxas no prazo sao aprendidos
  uma vez, na manha do meio do replay (03/12, regra fixa, dia nao escolhido), congelados, e as 7 manhas
  seguintes sao perguntadas com eles. Brier 0,206 contra 0,329 da taxa de cada fornecedor e 0,238 do melhor
  numero unico; peca com uma entrega no dia util seguinte em 80 de 80; um caminhao sozinho com 90% ou mais
  (96% em media) veio 84% das vezes. O README diz isso como e: um caminhao sozinho e otimista.
- Limite da falha: com zero falhas em n, a taxa de falha fica abaixo de cerca de 3/n com 95% de certeza
  (limite binomial exato): 1,3% para os 224 casos e 3,7% para os 80. O build confere os numeros.
- A API do proximo lote sem data agora responde para a data de negocio (sexta), como o resto do SCO, e
  devolve junto `lotOnShipDay`, o lote de segunda. A tela continua pedindo com asOf de segunda.
- A frase dos 21 dias no README foi lida ao contrario por dois jurados: agora diz que o lote com 21 dias
  exatos fica retido e nao embarca.
- O clima: a chamada ao Open-Meteo saiu de uma classe solta e virou uma operation da producao do SCO
  (adaptador HTTP de saida), chamada por um servico sem adaptador; aparece no rastro de mensagens. A
  latitude e a longitude vem de SC_Data.Location (o campo coordinates, quando latitude e longitude estao
  vazios), nao mais de parametros da classe.
