# Conciliador de pagamentos

Uma loja precisa conferir se o provedor repassou o líquido de cada pedido pago. A CLI cruza dois arquivos pela união dos identificadores de pagamento e gera uma fila de revisão. O resumo inclui todos os pagamentos. O CSV inclui somente os que precisam de análise.

## Executar

Instale GHC e cabal-install pelo [GHCup](https://www.haskell.org/ghcup/). GHC compila Haskell. O Cabal descreve os componentes e as dependências em `conciliador.cabal`. O comando `cabal` resolve essas dependências, compila e executa o projeto. Se você usa Maven, o arquivo .cabal cumpre parte do papel do pom.xml.

Abra o terminal na pasta que contém `conciliador.cabal`. Na primeira execução com acesso à internet, atualize o índice de pacotes.

```sh
ghc --version
cabal --version
cabal update
cabal test --test-show-details=direct
cabal run conciliador -- pedidos.csv repasses.csv --saida divergencias.csv
```

O primeiro `--` separa os argumentos do Cabal dos argumentos da aplicação. Ambiente verificado em Linux com GHC 9.0.2 e cabal-install 3.4.1.0.

```text
Pagamentos: 16
Conciliado: 9
Valor divergente: 4
Repasse pendente: 2
Repasse sem pedido: 1
```

Compare o arquivo gerado com `esperado.csv`. No PowerShell, o comando abaixo não imprime diferenças quando as linhas coincidem.

```powershell
Compare-Object (Get-Content esperado.csv) (Get-Content divergencias.csv)
```

## Lote fictício da loja

O lote contém 15 pedidos e 14 repasses em ordens diferentes. São 16 chaves distintas e 7 linhas de revisão. Os valores abaixo estão em centavos.

| Pagamento | Esperado | Recebido | Diferença | Resultado |
|---|---:|---:|---:|---|
| PAY-1001 | 12600 | 12600 | 0 | Conciliado |
| PAY-1002 | 4590 | 4590 | 0 | Conciliado, com taxa zero |
| PAY-1008 | 582 | — | — | Repasse pendente |
| PAY-1010 | 12076 | — | — | Repasse pendente |
| PAY-1012 | 18420 | 18370 | −50 | Valor divergente |
| PAY-1013 | 6547 | 6647 | +100 | Valor divergente |
| PAY-1014 | 1251 | 0 | −1251 | Valor divergente |
| PAY-1015 | 28120 | 28119 | −1 | Valor divergente |
| PAY-1016 | — | 7390 | — | Repasse sem pedido |

PAY-1014 tem um repasse registrado de R$ 0,00. PAY-1008 tem o campo recebido em branco no relatório porque seu repasse está ausente. Os pedidos com vírgula, aspas e acentos demonstram a leitura e a escrita de campos CSV. O identificador `000014` preserva os zeros à esquerda.

## Etapa 1 — verificar o domínio isoladamente

Leia `src/Dominio.hs`. A chave do mapa é o payment_id. Os registros armazenam apenas os dados específicos de cada lado. Abra `cabal repl lib:conciliador` e rode no GHCi:

```haskell
:set -XOverloadedStrings
import Dominio
import qualified Data.Map.Strict as M
let p = Pedido "002" 5000 150
esperado p
diferenca p (Repasse 4800)
let ps = M.singleton "P2" p
conciliar ps M.empty
conciliar ps (M.singleton "P2" (Repasse 4850))
:quit
```

Confira 4850, −50, um RepassePendente e um Conciliado, nessa ordem. Experimente trocar 4850 por 4900 e preveja a diferença antes de executar.

`Resultado` é uma soma de quatro alternativas, semelhante a uma sealed interface com records em Java. RepasseSemPedido carrega apenas Repasse. Não existe campo pedido que precise receber null. ValorDivergente guarda os dois dados de origem e a diferença é calculada a partir deles. A função pura pode ser testada sem disco, relógio ou mocks.

O cruzamento equivale a um FULL OUTER JOIN. Em `mergeWithKey`, a primeira função trata chaves comuns. As outras duas tratam as exclusivas de cada lado. Retornar Just mantém a chave. Um INNER JOIN esconderia PAY-1008, PAY-1010 e PAY-1016. Construir os mapas custa O(n log n) para n registros totais e o lote cabe em memória por premissa. O relatório segue a ordem textual das chaves.

## Etapa 2 — validar os arquivos

Leia `src/Arquivos.hs`. Use CSV UTF-8, com ou sem BOM, separador vírgula e finais LF ou CRLF. Os cabeçalhos devem seguir a ordem exata abaixo.

- pedidos.csv — `pedido_id,payment_id,valor_bruto_centavos,taxa_centavos`
- repasses.csv — `payment_id,valor_liquido_centavos`

O cassava interpreta aspas, aspas duplicadas e campos multilinha. O contador indica registros lógicos, incluindo o cabeçalho como 1. Aceita-se somente o cabeçalho para representar um lote vazio. Uma linha em branco é inválida.

- BRL em centavos inteiros. Integer evita arredondamento binário e limites de inteiros de largura fixa. Por escolha do MVP, só aceitamos dígitos de 0 a 9 e taxa até o bruto.
- Os campos são obrigatórios. Espaços nas extremidades são removidos. IDs são texto, preservam zeros à esquerda e diferenciam maiúsculas de minúsculas.
- Um payment_id pode aparecer uma vez em cada arquivo. A validação verifica a existência da chave antes da inserção. Inserir diretamente poderia sobrescrever um pagamento.
- A janela é a dos arquivos fornecidos. Pendente indica ausência nessa janela. Para afirmar atraso seria preciso conhecer o vencimento.

A validação retorna Either. Left descreve a primeira falha e Right entrega o mapa. Erros de entrada encerram a execução com código diferente de zero. Divergências de negócio são resultados válidos e retornam sucesso. Após validar os dois lotes, o programa escreve em um temporário no diretório de destino e só então renomeia o arquivo. Uma execução válida substitui o relatório anterior. Use um caminho de saída distinto das entradas.

## Etapa 3 — demonstrar a CLI em entrevista

1. Execute o exemplo. Explique por que 29 linhas de dados representam 16 pagamentos distintos e 7 exigem revisão.
2. Em uma cópia de repasses.csv, troque o repasse de PAY-1012 de 18370 para 18420. Execute com a cópia e confira que esse pagamento saiu do relatório e foi contado como conciliado.
3. Acrescente uma segunda linha `PAY-1001,12600` à cópia. Execute de novo. Mostre o erro de duplicidade e o relatório preservado. No PowerShell, confira o código com `$LASTEXITCODE`.
4. Abra `test/Spec.hs`. Mostre o teste de zero recebido, o de aspas incompletas e o de falha no fim do arquivo. Explique por que são problemas diferentes.

## Evoluções

Repasses parciais exigiriam identificar cada evento separadamente e definir quando somá-los. Estornos exigiriam regras de sinal e data. Uma API e um banco de dados poderiam reutilizar o domínio com outros adaptadores. Para lotes grandes, avalie processamento por partições ou junção de fluxos ordenados.
