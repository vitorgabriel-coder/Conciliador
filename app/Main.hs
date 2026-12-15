module Main where

import Arquivos (executar)
import qualified Data.Map.Strict as M
import Dominio
import System.Environment (getArgs)
import System.Exit (die)
import System.IO.Error (catchIOError)

main :: IO ()
main = do
  args <- getArgs
  case args of
    [p,r,"--saida",s] -> catchIOError (executar p r s >>= resumo) (die . show)
    _ -> die "Uso: conciliador pedidos.csv repasses.csv --saida divergencias.csv"

resumo :: M.Map PaymentId Resultado -> IO ()
resumo resultados = do
  putStrLn ("Pagamentos: " ++ show (M.size resultados))
  let xs = M.elems resultados
      contar nome itens = putStrLn (nome ++ ": " ++ show (length itens))
  contar "Conciliado" [() | Conciliado _ <- xs]
  contar "Valor divergente" [() | ValorDivergente _ _ <- xs]
  contar "Repasse pendente" [() | RepassePendente _ <- xs]
  contar "Repasse sem pedido" [() | RepasseSemPedido _ <- xs]
