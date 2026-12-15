{-# LANGUAGE OverloadedStrings #-}
module Main where

import Arquivos
import Control.Exception (bracket)
import Control.Monad (unless, forM_, when)
import qualified Data.ByteString as B
import qualified Data.ByteString.Lazy as L
import Data.List (isInfixOf)
import qualified Data.Map.Strict as M
import Dominio
import System.Directory
import System.Exit (die)
import System.IO (hClose, openTempFile)
import System.IO.Error (tryIOError)

teste :: String -> Bool -> IO ()
teste nome ok = do
  unless ok (die ("FALHA: " ++ nome))
  putStrLn ("OK " ++ nome)

rejeita :: String -> Either String a -> IO ()
rejeita trecho resultado = teste trecho $ case resultado of
  Left msg -> isInfixOf trecho msg
  Right _ -> False

hp, hr :: B.ByteString
hp = "pedido_id,payment_id,valor_bruto_centavos,taxa_centavos\n"
hr = "payment_id,valor_liquido_centavos\n"

main :: IO ()
main = do
  let p = Pedido "001" 100 5
      ps = M.fromList [("a",p),("b",p),("c",p)]
      rs = M.fromList [("d",Repasse 0),("b",Repasse 96),("a",Repasse 95)]
      lote = conciliar ps rs
  teste "conciliado" (M.lookup "a" lote == Just (Conciliado p))
  teste "divergente" (M.lookup "b" lote == Just (ValorDivergente p (Repasse 96)))
  teste "pendente" (M.lookup "c" lote == Just (RepassePendente p))
  teste "sem pedido" (M.lookup "d" lote == Just (RepasseSemPedido (Repasse 0)))
  teste "sinais" (map (diferenca p . Repasse) [94,95,96] == [-1,0,1])
  teste "zero recebido" (M.lookup "a" (conciliar ps (M.singleton "a" (Repasse 0)))
                          == Just (ValorDivergente p (Repasse 0)))
  teste "somente cabeçalho" (pedidos hp == Right M.empty && repasses hr == Right M.empty)
  teste "aspas, vírgula e quebra de linha" $
    pedidos (hp <> "\"A,\"\"B\"\"\nC\",x,1,0\r\n") ==
      Right (M.singleton "x" (Pedido "A,\"B\"\nC" 1 0))
  rejeita "duplicado: x" (pedidos (hp <> "1,x,1,0\n2,x,1,0"))
  rejeita "duplicado: x" (repasses (hr <> "x,1\n x ,1"))
  rejeita "cabeçalho" (pedidos "")
  rejeita "cabeçalho" (repasses "payment_id,valor\n")
  rejeita "pedido_id vazio" (pedidos (hp <> ",x,1,0"))
  rejeita "payment_id vazio" (repasses (hr <> "  ,1"))
  rejeita "excede" (pedidos (hp <> "1,x,1,2"))
  rejeita "taxa_centavos vazio" (pedidos (hp <> "1,x,1,"))
  rejeita "4 colunas" (pedidos (hp <> "1,x,1"))
  rejeita "2 colunas" (repasses (hr <> "x,1,2"))
  rejeita "registro 2" (repasses (hr <> "\n"))
  rejeita "CSV inválido" (repasses (hr <> "\"x,123"))
  rejeita "aspas não fechadas" (repasses (hr <> "x,\"123"))
  rejeita "UTF-8" (repasses (hr <> "\xff,2"))
  forM_ ["1.5","-1","abc"] $ \v ->
    rejeita "inteiro" (repasses (hr <> "x," <> v))
  Right exemplosP <- pedidos <$> B.readFile "pedidos.csv"
  Right exemplosR <- repasses <$> B.readFile "repasses.csv"
  modelo <- L.readFile "esperado.csv"
  teste "relatório completo" (relatorio (conciliar exemplosP exemplosR) == modelo)
  testeFalha

testeFalha :: IO ()
testeFalha = do
  dir <- getTemporaryDirectory
  let criar = do
        (caminho,h) <- openTempFile dir "lote.csv"
        hClose h
        pure caminho
      limpar f = do
        existe <- doesFileExist f
        when existe (removeFile f)
  bracket criar limpar $ \entrada -> bracket criar limpar $ \saida -> do
    B.writeFile entrada (hr <> "x,1\ny,2\nx,3\n")
    removeFile saida
    let rodar = tryIOError (executar "pedidos.csv" entrada saida)
    erro <- rodar
    teste "arquivo, registro e causa" $ case erro of
      Left e -> all (\s -> isInfixOf s (show e)) [entrada,"registro 4","duplicado: x"]
      Right _ -> False
    teste "sem saída parcial" . not =<< doesFileExist saida
    B.writeFile saida "anterior"
    _ <- rodar
    teste "preserva relatório anterior" . (== "anterior") =<< B.readFile saida
