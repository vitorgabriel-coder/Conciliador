{-# LANGUAGE OverloadedStrings #-}
module Arquivos (pedidos, repasses, relatorio, executar) where

import Control.Applicative ((<|>))
import Control.Exception (bracketOnError)
import Control.Monad (when)
import qualified Data.Attoparsec.ByteString.Char8 as A
import Data.Bifunctor (first)
import qualified Data.ByteString as B
import qualified Data.ByteString.Lazy as L
import qualified Data.Csv as Csv
import qualified Data.Csv.Parser as Parser
import qualified Data.Map.Strict as M
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as UTF
import qualified Data.Vector as V
import Dominio
import System.Directory (canonicalizePath, removeFile, renameFile)
import System.FilePath (takeDirectory)
import System.IO (hClose, openBinaryTempFile)
import Data.Maybe (mapMaybe)

type Lote a = M.Map PaymentId a
type Validacao a = Either String a

obrigatorio :: String -> Text -> Validacao Text
obrigatorio nome campo
  | T.null limpo = Left (nome ++ " vazio")
  | otherwise   = Right limpo
  where
    limpo = T.strip campo

centavos :: String -> Text -> Validacao Centavos
centavos nome campo = do
  t <- obrigatorio nome campo
  if T.all (\c -> c >= '0' && c <= '9') t
    then Right (read (T.unpack t))
    else Left (nome ++ " deve ser inteiro não negativo")

pedidos :: B.ByteString -> Validacao (Lote Pedido)
pedidos = validar ["pedido_id","payment_id","valor_bruto_centavos","taxa_centavos"] linha
  where
    linha [p,k,b,t] = do
      ident <- obrigatorio "pedido_id" p
      chave <- obrigatorio "payment_id" k
      valor <- centavos "valor_bruto_centavos" b
      custo <- centavos "taxa_centavos" t
      when (custo > valor) (Left "taxa_centavos excede valor_bruto_centavos")
      pure (chave, Pedido ident valor custo)
    linha _ = Left "esperadas 4 colunas"

repasses :: B.ByteString -> Validacao (Lote Repasse)
repasses = validar ["payment_id","valor_liquido_centavos"] linha
  where
    linha [k,v] = do
      chave <- obrigatorio "payment_id" k
      valor <- centavos "valor_liquido_centavos" v
      pure (chave, Repasse valor)
    linha _ = Left "esperadas 2 colunas"

-- Preserva linhas vazias para rejeitá-las e respeita campos multilinha.
registro :: B.ByteString -> Validacao ([Text], B.ByteString)
registro bs =
  case A.feed (A.parse parser bs) B.empty of
    A.Done resto (raw, campos) -> do
      -- O cassava pode aceitar o fim do arquivo dentro de um campo citado.
      when (odd (B.count 34 raw)) (Left "CSV inválido (aspas não fechadas)")
      textos <- first (const "UTF-8 inválido") (traverse UTF.decodeUtf8' (V.toList campos))
      pure (textos, resto)
    _ -> Left "CSV inválido (verifique aspas e separadores)"
  where
    parser = A.match (Parser.record 44) <* (A.endOfLine <|> A.endOfInput)

validar :: [Text] -> ([Text] -> Validacao (PaymentId,a)) -> B.ByteString -> Validacao (Lote a)
validar cabecalho converter bytes = do
  let semBom = maybe bytes id (B.stripPrefix "\xEF\xBB\xBF" bytes)
  (nomes, resto) <- first ("cabeçalho: " ++) (registro semBom)
  when (nomes /= cabecalho) $
    Left ("cabeçalho esperado: " ++ T.unpack (T.intercalate "," cabecalho))
  percorrer (2 :: Int) M.empty resto
  where
    percorrer n mapa bs
      | B.null bs = Right mapa
      | otherwise = do
          let contexto msg = "registro " ++ show n ++ ": " ++ msg
          (campos, resto) <- first contexto (registro bs)
          (k, valor) <- first contexto (converter campos)
          when (M.member k mapa) $
            Left (contexto ("payment_id duplicado: " ++ T.unpack k))
          percorrer (n+1) (M.insert k valor mapa) resto

relatorio :: Lote Resultado -> L.ByteString
relatorio resultados =
  Csv.encode (titulos : mapMaybe linha (M.toAscList resultados))
  where
    titulos =
      [ "payment_id", "pedido_id", "resultado"
      , "esperado_centavos", "recebido_centavos", "diferenca_centavos"
      ]

    numero = T.pack . show

    linha (chave, resultado) = case resultado of
      Conciliado _ -> Nothing

      ValorDivergente pedido repasse -> Just
        [ chave, pedidoId pedido, "Valor divergente"
        , numero (esperado pedido), numero (recebido repasse)
        , numero (diferenca pedido repasse)
        ]

      RepassePendente pedido -> Just
        [ chave, pedidoId pedido, "Repasse pendente"
        , numero (esperado pedido), "", ""
        ]

      RepasseSemPedido repasse -> Just
        [ chave, "", "Repasse sem pedido"
        , "", numero (recebido repasse), ""
        ]

executar :: FilePath -> FilePath -> FilePath -> IO (Lote Resultado)
executar arqP arqR saida = do
  entradas <- mapM canonicalizePath [arqP, arqR]
  alvo <- canonicalizePath saida
  when (elem alvo entradas) (ioError (userError "a saída coincide com uma entrada"))
  ps <- ler arqP pedidos
  rs <- ler arqR repasses
  let resultados = conciliar ps rs
  bracketOnError (openBinaryTempFile (takeDirectory saida) "conciliacao.tmp")
    (\(tmp,h) -> hClose h >> removeFile tmp)
    (\(tmp,h) -> do
        L.hPut h (relatorio resultados)
        hClose h
        renameFile tmp saida)
  pure resultados
  where
    ler caminho validarArquivo = do
      bytes <- B.readFile caminho
      case validarArquivo bytes of
        Left erro -> ioError (userError (caminho ++ ": " ++ erro))
        Right lote -> pure lote
