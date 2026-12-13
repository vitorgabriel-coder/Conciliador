module Dominio where

import Data.Map.Strict (Map)
import qualified Data.Map.Strict as Map
import Data.Text (Text)

type PaymentId = Text
type Centavos = Integer

data Pedido = Pedido
  { pedidoId :: Text
  , bruto :: Centavos
  , taxa :: Centavos
  } deriving (Eq, Show)

newtype Repasse = Repasse { recebido :: Centavos } deriving (Eq, Show)

-- A chave do mapa já identifica o pagamento.
data Resultado
  = Conciliado Pedido
  | ValorDivergente Pedido Repasse
  | RepassePendente Pedido
  | RepasseSemPedido Repasse
  deriving (Eq, Show)

esperado :: Pedido -> Centavos
esperado p = bruto p - taxa p

diferenca :: Pedido -> Repasse -> Centavos
diferenca p r = recebido r - esperado p

conciliar :: Map PaymentId Pedido -> Map PaymentId Repasse -> Map PaymentId Resultado
conciliar = Map.mergeWithKey comparar (Map.map RepassePendente) (Map.map RepasseSemPedido)
  where
    comparar _ p r
      | diferenca p r == 0 = Just (Conciliado p)
      | otherwise          = Just (ValorDivergente p r)
