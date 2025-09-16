//+------------------------------------------------------------------+
//| Expert Advisor: Mohamed ANIBER                             |
//| Multi-indicateur adaptatif pour XAUUSD                           |
//+------------------------------------------------------------------+
#property strict

// === Paramètres utilisateur ===
input double RiskPercent = 10.0;
input int    ATRPeriod   = 14;
input int    ADXPeriod   = 14;
input int    EMASlow     = 50;
input int    EMAFast     = 21;
input int    RSIPeriod   = 14;
input int    StochK      = 14;
input int    StochD      = 3;
input int    StochSlowing= 3;
input int    BBPeriod    = 20;
input double BBDeviation = 2.0;
input int    MACDFast    = 12;
input int    MACDSlow    = 26;
input int    MACDSignal  = 9;
input double ADXTrendThreshold = 25.0; // Seuil pour régime de tendance
input bool   EnableReversal = false;    // Activer/désactiver le retournement
input bool   EnableTrailing = false;    // Activer/désactiver le trailing stop
input bool   EnableVolatilityFilter = true;      // Filtrer la volatilité excessive
input ENUM_TIMEFRAMES VolatilityTF = PERIOD_M5;  // TF pour mesurer la volatilité
input double MaxATRPercent = 0.003;              // ATR/Close max (ex: 0.003 = 0.3%)
input bool   EnableSpreadFilter = true;          // Filtre via spread broker
input int    SpreadAvgPeriod = 200;              // Période EMA du spread (ticks)
input double SpreadMultiplier = 2.0;             // Seuil: spread > X * spread_moyen
input bool   EnableScheduleFilter = true;        // Autoriser trading selon tranches embarquées
input int    ATRHistoryPeriod = 600; // Nombre de bougies pour la moyenne ATR historique
input double ATRLowThresholdRatio = 0.6; // Ratio ATR bas (ex: 0.6 = 60% de la moyenne)
input double ATRHighThresholdRatio = 2.0; // Ratio ATR excessive (ex: 2.0 = 200% de la moyenne)
input int    MaxStaticSpread = 80; // Limite absolue du spread en points

// === Variables globales ===
string SYMBOL = Symbol();
int    TIMEFRAME = Period();

// === Gestion du risque dynamique ===
double DynamicRiskPercent = 0;
datetime LastTradeCloseTime = 0;
int ConsecutiveSLCount = 0;  // compteur de stop-loss consécutifs

// === Variables globales supplémentaires ===
datetime LastTradeTime = 0; // Heure du dernier trade
int MaxOpenTrades = 10;    // Nombre maximum de trades ouverts
int TradeInterval = 10;   // Intervalle minimum entre deux trades en minutes
double SpreadEMA = 0.0;   // EMA du spread en points
bool   ScheduleLoaded = false; // calendrier chargé
int    TradingSchedule[7][96]; // [weekday 0..6][bin 0..95] valeur >0 = autorisé

// === Chargement du calendrier embarqué (heure HH:MM ; Lundi..Vendredi) ===
bool LoadTradingSchedule() {
   // Réinitialiser
   for(int d=0; d<7; d++) for(int b=0; b<96; b++) TradingSchedule[d][b] = 0;

   // Tranches autorisées embarquées (bins 15 min) d'après l'analyse
   // 0=Dim, 1=Lun, 2=Mar, 3=Mer, 4=Jeu, 5=Ven, 6=Sam
   int monBins[] = {23,26,34,36,38,40,44,49,54,62,67,72,75,82};
   int tueBins[] = {20,36,37,38,42,45,52,60,61,75,85,87,90,94};
   int wedBins[] = {6,12,18,32,34,44,45,67,85,86}; // bin 20 et 61 retirés
   int thuBins[] = {17,20,28,42,43,62,63,79,82,90,95};
   int friBins[] = {5,11,19,35,40,89,90,94};

   for(int i=0;i<ArraySize(monBins);i++) TradingSchedule[1][monBins[i]] = 1;
   for(int i=0;i<ArraySize(tueBins);i++) TradingSchedule[2][tueBins[i]] = 1;
   for(int i=0;i<ArraySize(wedBins);i++) TradingSchedule[3][wedBins[i]] = 1;
   for(int i=0;i<ArraySize(thuBins);i++) TradingSchedule[4][thuBins[i]] = 1;
   for(int i=0;i<ArraySize(friBins);i++) TradingSchedule[5][friBins[i]] = 1;

   ScheduleLoaded = true;
   Print("Calendrier de trading embarqué chargé (Mon–Fri)");
   return true;
}

// === Vérifie si la tranche actuelle est autorisée (weekday+15min) ===
bool IsAllowedTimeNow() {
   if(!ScheduleLoaded) return true; // si non chargé, ne pas bloquer
   datetime now = TimeCurrent();
   int wd = TimeDayOfWeek(now); // 0=Dimanche..6=Samedi
   if(wd < 1 || wd > 5) return false; // autoriser seulement Lundi..Vendredi
   int bin = (TimeHour(now)*60 + TimeMinute(now))/15;
   if(bin < 0 || bin > 95) return false;
   return (TradingSchedule[wd][bin] > 0);
}

// === Fonctions utilitaires ===
double GetATR() {
   return iATR(SYMBOL, TIMEFRAME, ATRPeriod, 0);
}
double GetADX() {
   return iADX(SYMBOL, TIMEFRAME, ADXPeriod, PRICE_CLOSE, MODE_MAIN, 0);
}
double GetRSI() {
   return iRSI(SYMBOL, TIMEFRAME, RSIPeriod, PRICE_CLOSE, 0);
}
void GetStoch(double &k, double &d) {
   k = (double)iStochastic(SYMBOL, TIMEFRAME, StochK, StochD, StochSlowing, MODE_SMA, 0, MODE_MAIN, 0);
   d = (double)iStochastic(SYMBOL, TIMEFRAME, StochK, StochD, StochSlowing, MODE_SMA, 0, MODE_SIGNAL, 0);
}
void GetMACD(double &macd, double &signal) {
   macd = iMACD(SYMBOL, TIMEFRAME, MACDFast, MACDSlow, MACDSignal, PRICE_CLOSE, MODE_MAIN, 0);
   signal = iMACD(SYMBOL, TIMEFRAME, MACDFast, MACDSlow, MACDSignal, PRICE_CLOSE, MODE_SIGNAL, 0);
}
void GetBB(double &upper, double &lower) {
   upper = iBands(SYMBOL, TIMEFRAME, BBPeriod, 0, BBDeviation, PRICE_CLOSE, MODE_UPPER, 0);
   lower = iBands(SYMBOL, TIMEFRAME, BBPeriod, 0, BBDeviation, PRICE_CLOSE, MODE_LOWER, 0);
}
double GetEMA(int period) {
   return iMA(SYMBOL, TIMEFRAME, period, 0, MODE_EMA, PRICE_CLOSE, 0);
}

// === Fonctions utilitaires MTF ===
double GetATR_TF(int timeframe, int period) {
   return iATR(SYMBOL, timeframe, period, 0);
}
double GetEMA_TF(int period, int timeframe) {
   return iMA(SYMBOL, timeframe, period, 0, MODE_EMA, PRICE_CLOSE, 0);
}
double GetRSI_TF(int period, int timeframe) {
   return iRSI(SYMBOL, timeframe, period, PRICE_CLOSE, 0);
}

// === Volatilité excessive via ATR% ===
bool IsVolatilityExcessive() {
   double atr = iATR(SYMBOL, (int)VolatilityTF, ATRPeriod, 0);
   double price = iClose(SYMBOL, (int)VolatilityTF, 0);
   if(atr <= 0 || price <= 0) return false; // ne pas bloquer si données manquantes
   double atrPct = atr / price;
   return (atrPct >= MaxATRPercent);
}

// === Biais H1 via EMA9/EMA21 ===
// Retourne 1 pour haussier (buy only), -1 pour baissier (sell only), 0 sinon
int GetH1Bias() {
   double ema9  = GetEMA_TF(9, PERIOD_H1);
   double ema21 = GetEMA_TF(21, PERIOD_H1);
   if(ema9 == 0 || ema21 == 0) return 0;
   if(ema9 > ema21) return 1;
   if(ema9 < ema21) return -1;
   return 0;
}

// === Consolidation M15 via RSI(14) dans [40,60] ===
bool IsM15Consolidation() {
   double rsi = GetRSI_TF(14, PERIOD_M15);
   if(rsi == 0) return false;
   return (rsi >= 40.0 && rsi <= 60.0);
}

// === Trailing stop dynamique basé sur ATR(M1) ===
void ApplyTrailingStops(double trailDistance) {
   if(trailDistance <= 0) return;
   for(int i=0; i<OrdersTotal(); i++) {
      if(!OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) continue;
      if(OrderSymbol() != SYMBOL || OrderMagicNumber() != 0) continue;

      int type = OrderType();
      double newSL = 0;
      bool needModify = false;

      if(type == OP_BUY) {
         newSL = Bid - trailDistance;
         if(OrderStopLoss() < newSL) needModify = true;
      } else if(type == OP_SELL) {
         newSL = Ask + trailDistance;
         if(OrderStopLoss() == 0 || OrderStopLoss() > newSL) needModify = true;
      }

      if(needModify) {
         bool ok = OrderModify(OrderTicket(), OrderOpenPrice(), newSL, OrderTakeProfit(), 0, clrYellow);
         if(!ok) {
            int err = GetLastError();
            Print("Erreur trailing stop (", OrderTicket(), ") : ", err);
            ResetLastError();
         }
      }
   }
}

// -----------------------------------------------------------------------------
// آية الكرسي (البقرة: 255)
// ﴿ اللَّهُ لَا إِلَٰهَ إِلَّا هُوَ الْحَيُّ الْقَيُّومُ ۚ لَا تَأْخُذُهُ سِنَةٌ وَلَا نَوْمٌ ۚ 
// لَهُ مَا فِي السَّمَاوَاتِ وَمَا فِي الْأَرْضِ ۗ مَنْ ذَا الَّذِي يَشْفَعُ عِندَهُ إِلَّا بِإِذْنِهِ ۚ 
// يَعْلَمُ مَا بَيْنَ أَيْدِيهِمْ وَمَا خَلْفَهُمْ ۖ وَلَا يُحِيطُونَ بِشَيْءٍ مِّنْ عِلْمِهِ إِلَّا بِمَا شَاءَ ۚ 
// وَسِعَ كُرْسِيُّهُ السَّمَاوَاتِ وَالْأَرْضَ ۖ وَلَا يَئُودُهُ حِفْظُهُمَا ۚ وَهُوَ الْعَلِيُّ الْعَظِيمُ ﴾
//
// Lecture spirituelle de cette noble ayah avant chaque phase d’analyse des données.
// (Aucune sortie à l’écran, ni exécution vocale.)
// -----------------------------------------------------------------------------
// ==================== Début de l’analyse algorithmique ====================

// === Détection du régime de marché ===
bool IsTrending() {
   return (GetADX() > ADXTrendThreshold);
}

// === Système de vote des indicateurs (6 indicateurs) ===
int GetBuyVotes(bool trending) {
   int votes = 0;
   double rsi = GetRSI();
   double k, d; GetStoch(k, d);
   double macd, macdSignal; GetMACD(macd, macdSignal);
   double emaFast = GetEMA(EMAFast);
   double emaSlow = GetEMA(EMASlow);
   double upperBB, lowerBB; GetBB(upperBB, lowerBB);
   double price = Close[0];

   // RSI
   if(rsi < (trending ? 35 : 40)) votes++;
   // Stochastique
   if(k < 20 && d < 20 && k > d) votes++;
   // MACD
   if(macd > macdSignal) votes++;
   // EMA
   if(emaFast > emaSlow) votes++;
   // Bollinger (reversion ou pullback)
   if(trending) {
      if(price < emaFast && price < lowerBB) votes++; // pullback dans tendance
   } else {
      if(price < lowerBB) votes++; // extrême de range
   }
   // ADX direction (bonus si tendance haussière forte)
   if(trending && emaFast > emaSlow) votes++;
   return votes;
}

int GetSellVotes(bool trending) {
   int votes = 0;
   double rsi = GetRSI();
   double k, d; GetStoch(k, d);
   double macd, macdSignal; GetMACD(macd, macdSignal);
   double emaFast = GetEMA(EMAFast);
   double emaSlow = GetEMA(EMASlow);
   double upperBB, lowerBB; GetBB(upperBB, lowerBB);
   double price = Close[0];

   // RSI
   if(rsi > (trending ? 65 : 60)) votes++;
   // Stochastique
   if(k > 80 && d > 80 && k < d) votes++;
   // MACD
   if(macd < macdSignal) votes++;
   // EMA
   if(emaFast < emaSlow) votes++;
   // Bollinger (reversion ou pullback)
   if(trending) {
      if(price > emaFast && price > upperBB) votes++; // pullback dans tendance
   } else {
      if(price > upperBB) votes++; // extrême de range
   }
   // ADX direction (bonus si tendance baissière forte)
   if(trending && emaFast < emaSlow) votes++;
   return votes;
}

// Vérifie s'il y a déjà un ordre ouvert sur le symbole
bool HasOpenOrder() {
   for(int i=0; i<OrdersTotal(); i++) {
      if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) {
         if(OrderSymbol() == SYMBOL && OrderMagicNumber() == 0) {
            return true;
         }
      }
   }
   return false;
}

// Calcul dynamique du lot selon le risque et le stop
double CalculateLot(double stopLoss) {
   double riskMoney = AccountBalance() * DynamicRiskPercent / 100.0;
   double tickValue = MarketInfo(SYMBOL, MODE_TICKVALUE);
   double tickSize = MarketInfo(SYMBOL, MODE_TICKSIZE);
   double lotStep = MarketInfo(SYMBOL, MODE_LOTSTEP);
   double minLot = MarketInfo(SYMBOL, MODE_MINLOT);
   double contractSize = MarketInfo(SYMBOL, MODE_LOTSIZE);
   double leverage = AccountLeverage();
   double price = MarketInfo(SYMBOL, MODE_ASK); // Utiliser le prix actuel pour le calcul

   // Vérifications des valeurs nulles ou invalides
   if (stopLoss <= 0 || tickValue <= 0 || tickSize <= 0 || leverage <= 0 || price <= 0 || contractSize <= 0) {
      Print("Erreur: Valeurs invalides pour le calcul du lot. stopLoss=", stopLoss, ", tickValue=", tickValue, ", tickSize=", tickSize, ", leverage=", leverage, ", price=", price, ", contractSize=", contractSize);
      return 0.0;
   }

   // Calcul du lot basé sur le risque
   double lotByRisk = riskMoney / (stopLoss * tickValue / tickSize);

   // Calcul du lot maximum autorisé par la marge disponible
   double freeMargin = AccountFreeMargin();
   double lotByMargin = (freeMargin * leverage) / (price * contractSize);

   // Prendre le minimum entre le lot basé sur le risque et celui basé sur la marge
   double lot = MathMin(lotByRisk, lotByMargin);

   // Ajuster au pas de lot et vérifier le lot minimum
   lot = MathFloor(lot / lotStep) * lotStep;
   if (lot < minLot) lot = minLot;

   return NormalizeDouble(lot, 2);
}

// Vérifie si le trading est autorisé le lundi pendant les créneaux horaires optimisés (en heure GMT)
// (Ancienne fonction IsTradingHour supprimée — calendrier désormais embarqué)


// Ferme les positions ouvertes sur le symbole
void CloseOpenPosition() {
   for(int i=0; i<OrdersTotal(); i++) {
      if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) {
         if(OrderSymbol() == SYMBOL && OrderMagicNumber() == 0) {
            bool closed = false;
            if(OrderType() == OP_BUY)
               closed = OrderClose(OrderTicket(), OrderLots(), Bid, 3, clrRed);
            if(OrderType() == OP_SELL)
               closed = OrderClose(OrderTicket(), OrderLots(), Ask, 3, clrGreen);
            if(!closed) {
               Print("Erreur lors de la fermeture de la position : ", GetLastError());
            }
         }
      }
   }
}

// === Fonction pour compter les trades ouverts ===
int CountOpenTrades() {
   int count = 0;
   for(int i=0; i<OrdersTotal(); i++) {
      if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) {
         if(OrderSymbol() == SYMBOL && OrderMagicNumber() == 0) {
            count++;
         }
      }
   }
   return count;
}

// === Logique principale modifiée ===
int start() {
   // Initialiser le risque dynamique au lancement ou au premier tick
   if(DynamicRiskPercent <= 0) DynamicRiskPercent = RiskPercent;

   // --- Gestion du risque dynamique selon le dernier trade ---
   // Appliquer la logique dans tous les cas (backtest ET trading réel)
   int totalHistory = OrdersHistoryTotal();
   datetime lastClose = 0;
   double lastProfit = 0;
   int lastType = -1;
   for(int i=totalHistory-1; i>=0; i--) {
      if(OrderSelect(i, SELECT_BY_POS, MODE_HISTORY)) {
         if(OrderSymbol() == SYMBOL && OrderMagicNumber() == 0) {
            if(OrderCloseTime() > lastClose) {
               lastClose = OrderCloseTime();
               lastType = OrderType();
               lastProfit = OrderProfit();
            }
         }
      }
   }
   // Ajustement dynamique du risque à la fermeture d'un nouveau trade seulement
   if(lastClose > LastTradeCloseTime) {
      if(lastType==OP_BUY || lastType==OP_SELL) {
         if(lastProfit > 0) {
            // Take Profit réussi
            DynamicRiskPercent = RiskPercent;
            ConsecutiveSLCount = 0;
         } else {
            // Stop Loss ou perte
            ConsecutiveSLCount++;
            DynamicRiskPercent = RiskPercent * (ConsecutiveSLCount * 3.0);
         }
      }
      LastTradeCloseTime = lastClose;
   }

   // Suppression de la fermeture automatique à 23h49

   // Mise à jour EMA du spread (points)
   int spreadPts = (int)MarketInfo(SYMBOL, MODE_SPREAD);
   if(spreadPts > 0 && SpreadAvgPeriod > 0) {
      double alpha = 2.0 / (SpreadAvgPeriod + 1.0);
      if(SpreadEMA <= 0) SpreadEMA = spreadPts;
      else SpreadEMA = SpreadEMA + (spreadPts - SpreadEMA) * alpha;
   }

   // Calcul ATR M1 pour SL/TP d'exécution (+ trailing optionnel)
   double atrM1 = GetATR_TF(PERIOD_M1, ATRPeriod);
   if(EnableTrailing && atrM1 > 0) {
      double trailDistance = atrM1 * 0.5; // Trailing Stop dynamique
      ApplyTrailingStops(trailDistance);
   }

   // Heures de trading ignorées: EA autorisé à trader en continu

   // Vérification de l'intervalle entre les trades
   if(TimeCurrent() - LastTradeTime < TradeInterval * 60) return 0;

   // Vérification du nombre de trades ouverts
   if(CountOpenTrades() >= MaxOpenTrades) return 0;

   // Vérification de retournement sur position ouverte
   if(EnableReversal) {
      for(int i=0; i<OrdersTotal(); i++) {
         if(OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) {
            if(OrderSymbol() == SYMBOL && OrderMagicNumber() == 0) {
               int PositionType = OrderType();
               double atr = GetATR();
               double spread = MarketInfo(SYMBOL, MODE_SPREAD) * Point;
               double entry = OrderOpenPrice();
               double minProfit = atr * 0.5 + spread;

               if(PositionType == OP_BUY) {
                  if(Bid < entry + minProfit) continue; // Ne pas activer le retournement si profit insuffisant
               }
               if(PositionType == OP_SELL) {
                  if(Ask > entry - minProfit) continue; // Ne pas activer le retournement si profit insuffisant
               }

               int reversalScore = 0;

               // MACD sur le timeframe courant (coefficient 2)
               double macdMain = iMACD(SYMBOL, TIMEFRAME, 12, 26, 9, PRICE_CLOSE, MODE_MAIN, 0);
               double macdSignal = iMACD(SYMBOL, TIMEFRAME, 12, 26, 9, PRICE_CLOSE, MODE_SIGNAL, 0);
               if(PositionType == OP_BUY && macdMain < macdSignal) reversalScore += 2;
               if(PositionType == OP_SELL && macdMain > macdSignal) reversalScore += 2;

               // Stochastique sur le timeframe courant
               double k = (double)iStochastic(SYMBOL, TIMEFRAME, 5, 3, 3, MODE_SMA, 0, MODE_MAIN, 0);
               double d = (double)iStochastic(SYMBOL, TIMEFRAME, 5, 3, 3, MODE_SMA, 0, MODE_SIGNAL, 0);
               if(PositionType == OP_BUY && k < d && k < 80 && (double)iStochastic(SYMBOL, TIMEFRAME, 5, 3, 3, MODE_SMA, 0, MODE_MAIN, 1) > 80)
                  reversalScore++;
               if(PositionType == OP_SELL && k > d && k > 20 && (double)iStochastic(SYMBOL, TIMEFRAME, 5, 3, 3, MODE_SMA, 0, MODE_MAIN, 1) < 20)
                  reversalScore++;

               // ADX sur le timeframe courant
               double adx = iADX(SYMBOL, TIMEFRAME, 14, PRICE_CLOSE, MODE_MAIN, 0);
               if(adx < 20) reversalScore++;

               // Si score >= 3, on ferme la position
               if(reversalScore >= 3) {
                  CloseOpenPosition();
                  return 0;
               }
            }
         }
      }
   }

   if(HasOpenOrder()) return 0;

   // Filtre calendrier basé sur istradingtime.csv (autoriser uniquement les créneaux > 0)
   if(EnableScheduleFilter) {
      if(!ScheduleLoaded) LoadTradingSchedule();
      // if(!IsAllowedTimeNow()) return 0; // Désactivé sur demande
   }

   // Filtres MTF: Biais H1 et Consolidation M15
   int h1Bias = GetH1Bias();
   if(h1Bias == 0) return 0; // pas de trade si EMA9 ~ EMA21 sur H1
   if(IsM15Consolidation()) return 0; // pas de trade en consolidation M15

   // Filtre de volatilité excessive
   if(EnableVolatilityFilter && IsVolatilityExcessive()) return 0;

   // Filtre via spread anormalement élevé
   if(EnableSpreadFilter && SpreadEMA > 0 && spreadPts > SpreadMultiplier * SpreadEMA) return 0;

   // Filtre spread statique (absolu)
   if(EnableSpreadFilter && spreadPts > MaxStaticSpread) {
      Print("Filtre spread statique: spread actuel ", spreadPts, " > limite absolue ", MaxStaticSpread, " points - pas de trade.");
      return 0;
   }

   // Calcul de la moyenne ATR historique sur M1
   double atrSum = 0.0;
   int atrCount = 0;
   for(int i=0; i<ATRHistoryPeriod; i++) {
      double atrVal = iATR(SYMBOL, PERIOD_M1, ATRPeriod, i);
      if(atrVal > 0) {
         atrSum += atrVal;
         atrCount++;
      }
   }
   double atrMean = (atrCount > 0) ? atrSum / atrCount : 0.0;

   // Filtre ATR trop bas (si ATR actuel < ratio * moyenne historique)
   if(atrMean > 0 && atrM1 < ATRLowThresholdRatio * atrMean) {
      Print("Filtre ATR: ATR trop bas (", atrM1, " < ", ATRLowThresholdRatio, " * ", atrMean, ") - pas de trade.");
      return 0;
   }

   // Filtre ATR excessive (si ATR actuel > ratio * moyenne historique)
   if(atrMean > 0 && atrM1 > ATRHighThresholdRatio * atrMean) {
      Print("Filtre ATR: ATR excessive (", atrM1, " > ", ATRHighThresholdRatio, " * ", atrMean, ") - pas de trade.");
      return 0;
   }

   bool trending = IsTrending();
   if(atrM1 <= 0) {
      Print("Erreur: ATR(M1) nul ou données historiques insuffisantes pour ", SYMBOL);
      return 0;
   }
   double stopLoss = atrM1 * 3.5;   // SL basé sur ATR(14, M1)
   double takeProfit = atrM1 * 5.25; // TP basé sur ATR(14, M1)
   double lot = CalculateLot(stopLoss);

   if(lot <= 0) {
      Print("Erreur: lot calculé nul. Vérifiez le symbole (", SYMBOL, "), le spread, ou les paramètres du broker.");
      return 0;
   }

   int totalIndics = 6;
   int buyVotes = GetBuyVotes(trending);
   int sellVotes = GetSellVotes(trending);

   // Seuils adaptatifs
   int minVotes = trending ? 4 : 5; // 80% ou plus selon régime

   // Décision d'achat
   if(buyVotes >= minVotes && buyVotes > sellVotes && h1Bias == 1) {
      double price = Ask;
      double sl = price - stopLoss;
      double tp = price + takeProfit;
      int ticket = OrderSend(SYMBOL, OP_BUY, lot, price, 3, sl, tp, "Mohamed Buyِ", 0, 0, clrGreen);
      if(ticket > 0) {
         Print("Achat ouvert: ", price, " SL: ", sl, " TP: ", tp);
         LastTradeTime = TimeCurrent();
      }
   }
   // Décision de vente
   if(sellVotes >= minVotes && sellVotes > buyVotes && h1Bias == -1) {
      double price = Bid;
      double sl = price + stopLoss;
      double tp = price - takeProfit;
      int ticket = OrderSend(SYMBOL, OP_SELL, lot, price, 3, sl, tp, "Mohamed Sell", 0, 0, clrRed);
      if(ticket > 0) {
         Print("Vente ouverte: ", price, " SL: ", sl, " TP: ", tp);
         LastTradeTime = TimeCurrent();
      }
   }
   return 0;
}