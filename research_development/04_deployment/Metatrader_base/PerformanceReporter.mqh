//+------------------------------------------------------------------+
//|                                              PerformanceReporter.mqh |
//|                   Reporting + monitoring layer for MT5 strategies |
//|                   v4.00 — Durable outbox + broker reconciliation   |
//+------------------------------------------------------------------+
#property copyright "Alphaca Capital"
#property version   "4.01"

//+------------------------------------------------------------------+
//| Centralized defaults — override per strategy if needed            |
//+------------------------------------------------------------------+
#define DEFAULT_BACKEND_URL "https://performance-monitor-backend-prod.onrender.com"
#define REPORTER_ROOT       "AlphacaReporter"
#define REPORTER_VERSION    "4.01"

//+------------------------------------------------------------------+
//| v4.00 — integridad de datos                                       |
//| * La estrategia SIEMPRE sigue operando: el reporter nunca bloquea |
//|   el trading.                                                     |
//| * Cola persistente en Common\Files\AlphacaReporter\<id>\outbox: |
//|   cada evento se guarda en disco antes de enviarse y solo se      |
//|   borra al recibir HTTP 2xx. Sobrevive a reinicios, LiveUpdate y  |
//|   caídas del backend; se envía en orden.                          |
//| * Los trades se derivan SIEMPRE del historial del broker por      |
//|   ticket de posición (vivo y reconciliación generan el mismo      |
//|   payload) → el backend deduplica de forma exacta.                |
//| * Reconciliación al arrancar, al reconectar y periódicamente: no  |
//|   quedan huecos aunque el EA estuviera detenido.                  |
//| * Avisa si Algo Trading está deshabilitado (error 10027).         |
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Class that handles monitoring AND communication with the backend  |
//+------------------------------------------------------------------+
class PerformanceReporter
{
private:
   //--- Backend configuration
   string            m_backendUrl;
   string            m_authToken;
   string            m_strategyId;
   string            m_strategyName;
   string            m_instrument;
   string            m_timeframe;
   string            m_platform;
   int               m_sizing;
   string            m_dataType;
   bool              m_verbose;
   long              m_magicNumber;

   //--- Reporter state
   bool              m_startReported;
   int               m_barsWithoutTrade;
   bool              m_inactivityAlertSent;
   int               m_maxBarsWithoutTrade;
   bool              m_enableInactivityAlert;

   //--- Monitoring state
   int               m_totalTrades;
   int               m_wins;
   int               m_losses;
   double            m_grossProfit;
   double            m_grossLoss;
   double            m_dayStartEquity;
   double            m_peakEquity;
   double            m_maxDrawdownHit;
   int               m_lastDayKey;

   //--- v4: durable outbox, connection state and reconciliation
   string            m_dir;
   long              m_nextSeq;
   bool              m_connected;
   int               m_failStreak;
   long              m_poisonSeq[];          // events the server answered with HTTP 5xx (app error)
   int               m_poisonHits[];
   datetime          m_lastOkAt;
   datetime          m_disconnectedSince;
   bool              m_disconnectNoticeSent;
   int               m_heartbeatCount;
   int               m_reconcileDays;
   bool              m_tradeAllowedKnown;
   bool              m_tradeAllowed;
   ulong             m_reported[];

   //--- Internal methods
   void              SendPostRequest(string endpoint, string jsonPayload);
   int               Transmit(string endpoint, string jsonPayload);
   void              Enqueue(string endpoint, string jsonPayload);
   void              MarkResult(int httpCode, string endpoint);
   bool              WriteUtf8(string path, string text);
   bool              ReadUtf8(string path, string &text);
   string            SanitizeId(string value);
   long              ScanMaxSeq();
   void              LoadReported();
   bool              IsReported(ulong positionId);
   void              AddReported(ulong positionId);
   bool              BuildClosedPosition(ulong positionId, string &payload, double &profit);
   void              CheckTradePermission();
   string            FormatISODate(datetime dt);
   string            JsonEscape(string value);
   bool              IsReachable(int httpCode);
   int               BumpPoison(long seq);
   void              ClearPoison(long seq);
   int               BuildDayKey(datetime dt);

public:
                     PerformanceReporter(string backendUrl, string authToken, string strategyName, string instrument, string timeframe, int sizing, string dataType);
                    ~PerformanceReporter();

   //--- Backend communication
   void              ReportStrategyStarted();
   string            ReportSignalIntent(string signalKey, string symbol, string direction, double referencePrice, double volume);
   void              ReportExecutionUpdate(string signalId, string status, double filledVolume, double fillPrice, string reason = "");
   void              ReportTradeClosed(ulong ticket, string symbol, double entryPrice, double exitPrice, double volume, double profit, datetime entryTime, datetime exitTime, double commission, ENUM_POSITION_TYPE positionType, double swap = 0.0);
   void              ReportHealthAlert(string problemType, string details, string severity = "high");
   void              ReportCapital(double capital, string currency = "USD");
   void              SendHeartbeat();
   void              ReportPositionSnapshot();
   void              OnBarUpdate(int barsTotal);
   void              OnOrderRejected(string orderName, int errorCode, string comment);

   //--- Equity and drawdown monitoring (call on every tick)
   void              UpdateEquity();

   //--- Push/email alerts
   void              SendAlert(string message);

   //--- v4 integrity API
   int               FlushOutbox(int maxEvents = 25);
   int               ReconcileHistory();
   bool              IsConnected()       const { return m_connected; }
   int               PendingEvents();
   string            ConnectionLabel();
   void              SetReconcileDays(int days) { m_reconcileDays = (days > 0) ? days : 365; }

   //--- Getters
   int               GetTotalTrades()    const { return m_totalTrades; }
   int               GetWins()           const { return m_wins; }
   int               GetLosses()         const { return m_losses; }
   double            GetMaxDrawdownHit() const { return m_maxDrawdownHit; }
   double            GetWinRate()        const;
   double            GetProfitFactor()   const;
   double            GetDailyDD()        const;
   double            GetTotalDD()        const;
   string            GetStrategyId()     const { return m_strategyId; }

   //--- Configuration
   void              SetMaxBarsWithoutTrade(int bars) { m_maxBarsWithoutTrade = bars; }
   void              EnableInactivityAlert(bool enable) { m_enableInactivityAlert = enable; }
   void              SetVerbose(bool verbose) { m_verbose = verbose; }
   void              SetMagicNumber(long magic) { m_magicNumber = magic; }
};

//+------------------------------------------------------------------+
//| Constructor                                                       |
//+------------------------------------------------------------------+
PerformanceReporter::PerformanceReporter(string backendUrl, string authToken, string strategyName, string instrument, string timeframe, int sizing, string dataType)
   : m_strategyName(strategyName),
     m_instrument(instrument),
     m_timeframe(timeframe),
     m_sizing(sizing),
     m_dataType(dataType),
     m_verbose(false),
     m_magicNumber(0),
     m_startReported(false),
     m_barsWithoutTrade(0),
     m_inactivityAlertSent(false),
     m_maxBarsWithoutTrade(50),
     m_enableInactivityAlert(true),
     m_totalTrades(0),
     m_wins(0),
     m_losses(0),
     m_grossProfit(0.0),
     m_grossLoss(0.0),
     m_dayStartEquity(0.0),
     m_peakEquity(0.0),
     m_maxDrawdownHit(0.0),
     m_lastDayKey(0),
     m_nextSeq(1),
     m_connected(true),
     m_failStreak(0),
     m_lastOkAt(0),
     m_disconnectedSince(0),
     m_disconnectNoticeSent(false),
     m_heartbeatCount(0),
     m_reconcileDays(365),
     m_tradeAllowedKnown(false),
     m_tradeAllowed(true)
{
   m_backendUrl = (backendUrl == "") ? DEFAULT_BACKEND_URL : backendUrl;
   m_authToken  = authToken;

   m_platform   = "MT5";
   m_strategyId = strategyName + "_" + instrument + "_" + timeframe;

   m_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   m_peakEquity     = m_dayStartEquity;

   m_lastDayKey = BuildDayKey(TimeCurrent());

   m_dir = REPORTER_ROOT + "\\" + SanitizeId(m_strategyId);
   FolderCreate(REPORTER_ROOT, FILE_COMMON);
   FolderCreate(m_dir, FILE_COMMON);
   FolderCreate(m_dir + "\\outbox", FILE_COMMON);
   FolderCreate(m_dir + "\\dead", FILE_COMMON);
   m_nextSeq = ScanMaxSeq() + 1;
   LoadReported();
}

//+------------------------------------------------------------------+
//| Destructor                                                        |
//+------------------------------------------------------------------+
PerformanceReporter::~PerformanceReporter()
{
}

//+------------------------------------------------------------------+
//| Helper: ISO 8601 date format                                      |
//+------------------------------------------------------------------+
string PerformanceReporter::FormatISODate(datetime dt)
{
   // All report timestamps are UTC; MT5 callbacks supply broker-server time.
   dt -= (int)(TimeCurrent() - TimeGMT());
   MqlDateTime dtStruct;
   TimeToStruct(dt, dtStruct);
   return StringFormat("%04d-%02d-%02dT%02d:%02d:%02dZ",
                       dtStruct.year, dtStruct.mon, dtStruct.day,
                       dtStruct.hour, dtStruct.min, dtStruct.sec);
}

//+------------------------------------------------------------------+
//| Helper: build day key YYYYMMDD                                    |
//+------------------------------------------------------------------+
int PerformanceReporter::BuildDayKey(datetime dt)
{
   MqlDateTime s;
   TimeToStruct(dt, s);
   return s.year * 10000 + s.mon * 100 + s.day;
}

//+------------------------------------------------------------------+
//| Send POST request to the backend                                  |
//+------------------------------------------------------------------+
void PerformanceReporter::SendPostRequest(string endpoint, string jsonPayload)
{
   // Durable path: persist first, then try to deliver everything pending in order.
   Enqueue(endpoint, jsonPayload);
   FlushOutbox();
}

//+------------------------------------------------------------------+
//| Raw HTTP POST. Returns HTTP status or -1 (network/WebRequest).    |
//+------------------------------------------------------------------+
int PerformanceReporter::Transmit(string endpoint, string jsonPayload)
{
   if(StringLen(m_authToken) == 0)
   {
      if(m_verbose) Print("[ERROR] Backend API key is required; configure InpAuthToken");
      return -2;
   }
   string url = m_backendUrl + endpoint;
   string headers = "Content-Type: application/json\r\nAuthorization: Bearer " + m_authToken + "\r\n";
   char postData[];
   char resultData[];
   string resultHeaders;
   // UTF-8 payload without the trailing NUL that StringToCharArray appends.
   int dataSize = StringToCharArray(jsonPayload, postData, 0, WHOLE_ARRAY, CP_UTF8) - 1;
   if(dataSize < 0) return 400;
   ArrayResize(postData, dataSize);
   ResetLastError();
   int res = WebRequest("POST", url, headers, 5000, postData, resultData, resultHeaders);
   if(res == -1)
   {
      if(m_verbose) Print("[ERROR] WebRequest failed on ", endpoint, " | err=", GetLastError(),
                          " (add ", m_backendUrl, " to Tools > Options > Expert Advisors > Allow WebRequest)");
      return -1;
   }
   if(m_verbose)
   {
      if(res >= 200 && res < 300) Print("[OK] POST ", endpoint, " -> HTTP ", res);
      else Print("[ERROR] POST ", endpoint, " -> HTTP ", res, " | ", CharArrayToString(resultData, 0, WHOLE_ARRAY, CP_UTF8));
   }
   return res;
}

//+------------------------------------------------------------------+
//| Connection state machine (never blocks trading)                   |
//+------------------------------------------------------------------+
//+------------------------------------------------------------------+
//| Reachability: the monitor answered (even with an app error).      |
//| Gateway/unavailable/timeouts/auth/rate-limit count as offline.    |
//+------------------------------------------------------------------+
bool PerformanceReporter::IsReachable(int httpCode)
{
   if(httpCode < 200 || httpCode >= 600) return false;
   if(httpCode == 401 || httpCode == 403 || httpCode == 408 || httpCode == 429) return false;
   if(httpCode == 502 || httpCode == 503 || httpCode == 504) return false;
   return true;
}

int PerformanceReporter::BumpPoison(long seq)
{
   int n = ArraySize(m_poisonSeq);
   for(int i = 0; i < n; i++)
      if(m_poisonSeq[i] == seq) { m_poisonHits[i]++; return m_poisonHits[i]; }
   ArrayResize(m_poisonSeq, n + 1);
   ArrayResize(m_poisonHits, n + 1);
   m_poisonSeq[n] = seq;
   m_poisonHits[n] = 1;
   return 1;
}

void PerformanceReporter::ClearPoison(long seq)
{
   int n = ArraySize(m_poisonSeq);
   for(int i = 0; i < n; i++)
   {
      if(m_poisonSeq[i] != seq) continue;
      m_poisonSeq[i] = m_poisonSeq[n - 1];
      m_poisonHits[i] = m_poisonHits[n - 1];
      ArrayResize(m_poisonSeq, n - 1);
      ArrayResize(m_poisonHits, n - 1);
      return;
   }
}

void PerformanceReporter::MarkResult(int httpCode, string endpoint)
{
   bool ok = IsReachable(httpCode);
   if(ok)
   {
      bool wasDisconnected = !m_connected;
      m_failStreak = 0;
      m_lastOkAt = TimeCurrent();
      m_connected = true;
      if(wasDisconnected)
      {
         Print("[REPORTER] Connection to the performance monitor restored after ",
               (int)((TimeCurrent() - m_disconnectedSince) / 60), " min. Backfilling pending data.");
         m_disconnectedSince = 0;
         m_disconnectNoticeSent = false;
         ReconcileHistory();
         FlushOutbox(200);
      }
      return;
   }
   m_failStreak++;
   if(m_connected && m_failStreak >= 3)
   {
      m_connected = false;
      m_disconnectedSince = TimeCurrent();
      string msg = StringFormat("AlphacaHub | %s lost its connection to the performance monitor (%s, HTTP %d). "
                                "The strategy KEEPS TRADING; events are queued on disk and will be sent on reconnect.",
                                m_strategyId, endpoint, httpCode);
      Print("[REPORTER] ", msg);
      if(!m_disconnectNoticeSent)
      {
         m_disconnectNoticeSent = true;
         SendNotification(msg);
         SendMail("AlphacaHub | " + m_strategyId + " disconnected from the performance monitor", msg);
      }
   }
}

//+------------------------------------------------------------------+
//| Outbox helpers                                                    |
//+------------------------------------------------------------------+
string PerformanceReporter::SanitizeId(string value)
{
   string out = "";
   for(int i = 0; i < StringLen(value); i++)
   {
      ushort c = StringGetCharacter(value, i);
      bool keep = (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c == '-';
      out += keep ? ShortToString(c) : "_";
   }
   return out;
}

bool PerformanceReporter::WriteUtf8(string path, string text)
{
   uchar bytes[];
   int n = StringToCharArray(text, bytes, 0, WHOLE_ARRAY, CP_UTF8) - 1;
   if(n < 0) return false;
   int h = FileOpen(path, FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(h == INVALID_HANDLE) return false;
   uint written = FileWriteArray(h, bytes, 0, n);
   FileFlush(h);
   FileClose(h);
   return (int)written == n;
}

bool PerformanceReporter::ReadUtf8(string path, string &text)
{
   int h = FileOpen(path, FILE_READ | FILE_BIN | FILE_COMMON);
   if(h == INVALID_HANDLE) return false;
   uchar bytes[];
   uint n = FileReadArray(h, bytes, 0, (int)FileSize(h));
   FileClose(h);
   text = CharArrayToString(bytes, 0, (int)n, CP_UTF8);
   return true;
}

long PerformanceReporter::ScanMaxSeq()
{
   long maxSeq = 0;
   string name;
   long h = FileFindFirst(m_dir + "\\outbox\\*.evt", name, FILE_COMMON);
   if(h != INVALID_HANDLE)
   {
      do
      {
         long seq = StringToInteger(StringSubstr(name, 0, StringFind(name, ".")));
         if(seq > maxSeq) maxSeq = seq;
      } while(FileFindNext(h, name));
      FileFindClose(h);
   }
   return maxSeq;
}

void PerformanceReporter::Enqueue(string endpoint, string jsonPayload)
{
   string path = StringFormat("%s\\outbox\\%012I64d.evt", m_dir, m_nextSeq);
   m_nextSeq++;
   if(!WriteUtf8(path, endpoint + "\n" + jsonPayload))
   {
      // Disk failure: deliver directly so the event is not silently dropped.
      Print("[REPORTER] Could not persist event to ", path, " (err=", GetLastError(), "); sending directly.");
      MarkResult(Transmit(endpoint, jsonPayload), endpoint);
   }
}

int PerformanceReporter::PendingEvents()
{
   int count = 0;
   string name;
   long h = FileFindFirst(m_dir + "\\outbox\\*.evt", name, FILE_COMMON);
   if(h != INVALID_HANDLE)
   {
      do { count++; } while(FileFindNext(h, name));
      FileFindClose(h);
   }
   return count;
}

string PerformanceReporter::ConnectionLabel()
{
   int pending = PendingEvents();
   if(m_connected) return pending > 0 ? StringFormat("Monitor: connected | %d queued", pending) : "Monitor: connected";
   return StringFormat("Monitor: OFFLINE %d min | %d queued (trading continues)",
                       (int)((TimeCurrent() - m_disconnectedSince) / 60), pending);
}

//+------------------------------------------------------------------+
//| Deliver queued events oldest-first; stop at the first transient   |
//| failure to preserve order. Permanent 4xx go to \dead for audit.   |
//+------------------------------------------------------------------+
int PerformanceReporter::FlushOutbox(int maxEvents = 25)
{
   long seqs[];
   string name;
   long h = FileFindFirst(m_dir + "\\outbox\\*.evt", name, FILE_COMMON);
   if(h == INVALID_HANDLE) return 0;
   do
   {
      int n = ArraySize(seqs);
      ArrayResize(seqs, n + 1);
      seqs[n] = StringToInteger(StringSubstr(name, 0, StringFind(name, ".")));
   } while(FileFindNext(h, name));
   FileFindClose(h);
   ArraySort(seqs);

   int sent = 0;
   for(int i = 0; i < ArraySize(seqs) && sent < maxEvents; i++)
   {
      string path = StringFormat("%s\\outbox\\%012I64d.evt", m_dir, seqs[i]);
      string content;
      if(!ReadUtf8(path, content)) continue;
      int nl = StringFind(content, "\n");
      if(nl <= 0) { FileDelete(path, FILE_COMMON); continue; }
      string endpoint = StringSubstr(content, 0, nl);
      string payload = StringSubstr(content, nl + 1);
      int code = Transmit(endpoint, payload);
      MarkResult(code, endpoint);
      if(code >= 200 && code < 300)
      {
         FileDelete(path, FILE_COMMON);
         ClearPoison(seqs[i]);
         sent++;
         continue;
      }
      bool permanent = (code >= 400 && code < 500 && code != 401 && code != 403 && code != 408 && code != 429);
      if(permanent)
      {
         FileMove(path, FILE_COMMON, StringFormat("%s\\dead\\%012I64d.evt", m_dir, seqs[i]), FILE_COMMON | FILE_REWRITE);
         ClearPoison(seqs[i]);
         Print("[REPORTER] Event rejected permanently (HTTP ", code, ") moved to dead letters: ", endpoint);
         continue;
      }
      // v4.01: the server is up but fails on THIS event (HTTP 500/501/505+). Do not let one
      // poisoned event block the queue: skip it for now, dead-letter after 5 attempts.
      if(code >= 500 && IsReachable(code))
      {
         int hits = BumpPoison(seqs[i]);
         if(hits >= 5)
         {
            FileMove(path, FILE_COMMON, StringFormat("%s\\dead\\%012I64d.evt", m_dir, seqs[i]), FILE_COMMON | FILE_REWRITE);
            ClearPoison(seqs[i]);
            Print("[REPORTER] Event failed ", hits, " times with HTTP ", code, " (server error) - moved to dead letters: ", endpoint);
         }
         continue;
      }
      break; // transient outage: keep order, retry later
   }
   return sent;
}

//+------------------------------------------------------------------+
//| Reported-position ledger (local dedupe; backend also dedupes)     |
//+------------------------------------------------------------------+
void PerformanceReporter::LoadReported()
{
   ArrayResize(m_reported, 0);
   string text;
   if(!ReadUtf8(m_dir + "\\reported.txt", text)) return;
   string parts[];
   int n = StringSplit(text, '\n', parts);
   for(int i = 0; i < n; i++)
   {
      ulong id = (ulong)StringToInteger(parts[i]);
      if(id > 0) { int k = ArraySize(m_reported); ArrayResize(m_reported, k + 1); m_reported[k] = id; }
   }
}

bool PerformanceReporter::IsReported(ulong positionId)
{
   for(int i = 0; i < ArraySize(m_reported); i++) if(m_reported[i] == positionId) return true;
   return false;
}

void PerformanceReporter::AddReported(ulong positionId)
{
   int k = ArraySize(m_reported);
   ArrayResize(m_reported, k + 1);
   m_reported[k] = positionId;
   int h = FileOpen(m_dir + "\\reported.txt", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE) return;
   FileSeek(h, 0, SEEK_END);
   FileWriteString(h, StringFormat("%I64u\n", positionId));
   FileClose(h);
}

//+------------------------------------------------------------------+
//| Deterministic closed-trade payload from broker deals of a position|
//+------------------------------------------------------------------+
bool PerformanceReporter::BuildClosedPosition(ulong positionId, string &payload, double &profit)
{
   if(!HistorySelectByPosition(positionId)) return false;
   int deals = HistoryDealsTotal();
   double inVol = 0, inValue = 0, outVol = 0, outValue = 0, commission = 0, swap = 0;
   datetime entryTime = 0, exitTime = 0;
   string symbol = "";
   long magic = -1;
   int direction = 0;
   profit = 0;
   for(int i = 0; i < deals; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      long type = HistoryDealGetInteger(d, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;
      double vol = HistoryDealGetDouble(d, DEAL_VOLUME);
      double price = HistoryDealGetDouble(d, DEAL_PRICE);
      datetime t = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      commission += HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);
      swap += HistoryDealGetDouble(d, DEAL_SWAP);
      profit += HistoryDealGetDouble(d, DEAL_PROFIT);
      symbol = HistoryDealGetString(d, DEAL_SYMBOL);
      if(entry == DEAL_ENTRY_IN)
      {
         magic = HistoryDealGetInteger(d, DEAL_MAGIC);
         direction = (type == DEAL_TYPE_BUY) ? 1 : -1;
         inVol += vol; inValue += vol * price;
         if(entryTime == 0 || t < entryTime) entryTime = t;
      }
      else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT)
      {
         outVol += vol; outValue += vol * price;
         if(t > exitTime) exitTime = t;
      }
   }
   // Only fully closed positions of this EA.
   if(magic != m_magicNumber || inVol <= 0 || outVol + 1e-9 < inVol || exitTime <= entryTime) return false;
   payload = StringFormat(
      "{\"strategy_id\":\"%s\",\"ticket\":\"%I64u\",\"instrument\":\"%s\",\"entry_time\":\"%s\",\"exit_time\":\"%s\","
      "\"quantity\":%.4f,\"entry_price\":%.8f,\"exit_price\":%.8f,\"pnl\":%.8f,\"direction\":\"%s\","
      "\"cost\":%.2f,\"commission\":%.2f,\"swap\":%.2f,\"currency\":\"%s\",\"source\":\"broker_history\","
      "\"reporter_version\":\"%s\",\"account_login\":%I64d,\"timestamps_in_utc\":true,\"broker_utc_offset_minutes\":%d}",
      m_strategyId, positionId, symbol, FormatISODate(entryTime), FormatISODate(exitTime),
      inVol, inValue / inVol, outValue / outVol, profit, direction > 0 ? "Long" : "Short",
      commission, commission, swap, AccountInfoString(ACCOUNT_CURRENCY), REPORTER_VERSION,
      AccountInfoInteger(ACCOUNT_LOGIN), (int)((TimeCurrent() - TimeGMT()) / 60));
   return true;
}

//+------------------------------------------------------------------+
//| Rebuild counters from broker history and queue any closed trade   |
//| not yet reported (gaps from restarts, updates or outages).        |
//+------------------------------------------------------------------+
int PerformanceReporter::ReconcileHistory()
{
   if(m_magicNumber <= 0) return 0;
   datetime from = TimeCurrent() - (datetime)m_reconcileDays * 86400;
   if(!HistorySelect(from, TimeCurrent() + 86400)) return 0;
   ulong positions[];
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      // v4.01: do NOT filter exit deals by magic. Manual closes, broker stop-outs and
      // closes from another terminal carry magic 0; ownership is decided by the ENTRY
      // deal's magic inside BuildClosedPosition (which loads the whole position).
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY && entry != DEAL_ENTRY_INOUT) continue;
      ulong pos = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
      bool seen = false;
      for(int k = 0; k < ArraySize(positions); k++) if(positions[k] == pos) { seen = true; break; }
      if(!seen) { int n = ArraySize(positions); ArrayResize(positions, n + 1); positions[n] = pos; }
   }
   int queued = 0;
   m_totalTrades = 0; m_wins = 0; m_losses = 0; m_grossProfit = 0.0; m_grossLoss = 0.0;
   for(int i = 0; i < ArraySize(positions); i++)
   {
      string payload;
      double pnl;
      if(!BuildClosedPosition(positions[i], payload, pnl)) continue;
      m_totalTrades++;
      if(pnl >= 0) { m_wins++; m_grossProfit += pnl; } else { m_losses++; m_grossLoss += MathAbs(pnl); }
      if(IsReported(positions[i])) continue;
      Enqueue("/trades", payload);
      AddReported(positions[i]);
      queued++;
   }
   if(queued > 0) Print("[REPORTER] Reconciliation queued ", queued, " closed trade(s) from broker history.");
   return queued;
}

//+------------------------------------------------------------------+
//| Algo Trading permission (EAs cannot trade when it is disabled)    |
//+------------------------------------------------------------------+
void PerformanceReporter::CheckTradePermission()
{
   bool allowed = TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && MQLInfoInteger(MQL_TRADE_ALLOWED)
                  && AccountInfoInteger(ACCOUNT_TRADE_EXPERT);
   if(m_tradeAllowedKnown && allowed == m_tradeAllowed) return;
   m_tradeAllowedKnown = true;
   m_tradeAllowed = allowed;
   if(!allowed)
   {
      Print("[REPORTER] Algo Trading is DISABLED for this EA: orders will be rejected (10027).");
      ReportHealthAlert("AutoTrading disabled",
         "Algo Trading is disabled in the terminal or EA properties; orders are rejected with error 10027.", "critical");
   }
}

//+------------------------------------------------------------------+
//| Report strategy started                                           |
//+------------------------------------------------------------------+
void PerformanceReporter::ReportStrategyStarted()
{
   if(m_startReported) return;
   m_startReported = true;

   string payload = StringFormat(
      "{"
      "\"strategy_id\":\"%s\","
      "\"name\":\"%s\","
      "\"instrument\":\"%s\","
      "\"instrument_type\":\"CFD\","
      "\"timeframe\":\"%s\","
      "\"data_type\":\"%s\","
      "\"platform\":\"%s\","
      "\"sizing\":%d,"
      "\"start_date\":\"%s\","
      "\"timestamps_in_utc\":true,"
      "\"broker_utc_offset_minutes\":%d,"
      "\"state\":\"Running\""
      "}",
      m_strategyId, JsonEscape(m_strategyName), m_instrument,
      m_timeframe, m_dataType, m_platform,
      m_sizing, FormatISODate(TimeCurrent()), (int)((TimeCurrent() - TimeGMT()) / 60)
   );
   SendPostRequest("/strategies/start", payload);
   CheckTradePermission();
   ReconcileHistory();
   FlushOutbox(200);
}

//+------------------------------------------------------------------+
//| Record the reference price and requested size before an entry     |
//+------------------------------------------------------------------+
string PerformanceReporter::ReportSignalIntent(string signalKey, string symbol, string direction, double referencePrice, double volume)
{
   datetime now = TimeCurrent();
   string signalId = StringFormat("%s_%d_%s", m_strategyId, (int)now, signalKey);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double spreadPoints = point > 0 ? (ask - bid) / point : 0;
   string payload = StringFormat(
      "{\"event_type\":\"signal_intent\",\"payload\":{\"strategy_id\":\"%s\",\"signal_id\":\"%s\",\"symbol\":\"%s\",\"direction\":\"%s\",\"reference_price\":%.8f,\"volume\":%.4f,\"bid_price\":%.8f,\"ask_price\":%.8f,\"spread_points\":%.2f,\"timestamp\":\"%s\",\"timestamps_in_utc\":true,\"broker_utc_offset_minutes\":%d}}",
      m_strategyId, signalId, symbol, direction, referencePrice, volume,
      bid, ask, spreadPoints, FormatISODate(now), (int)((TimeCurrent() - TimeGMT()) / 60)
   );
   SendPostRequest("/monitor/events", payload);
   return signalId;
}

//+------------------------------------------------------------------+
//| Record the broker outcome for a previously reported signal       |
//+------------------------------------------------------------------+
void PerformanceReporter::ReportExecutionUpdate(string signalId, string status, double filledVolume, double fillPrice, string reason = "")
{
   reason = JsonEscape(reason);
   string fillPriceJson = (fillPrice > 0) ? DoubleToString(fillPrice, 8) : "null";
   string payload = StringFormat(
      "{\"event_type\":\"execution_update\",\"payload\":{\"strategy_id\":\"%s\",\"signal_id\":\"%s\",\"status\":\"%s\",\"filled_volume\":%.4f,\"fill_price\":%s,\"reason\":\"%s\",\"timestamp\":\"%s\",\"timestamps_in_utc\":true,\"broker_utc_offset_minutes\":%d}}",
      m_strategyId, signalId, status, filledVolume, fillPriceJson, reason, FormatISODate(TimeCurrent()), (int)((TimeCurrent() - TimeGMT()) / 60)
   );
   SendPostRequest("/monitor/events", payload);
}

//+------------------------------------------------------------------+
//| Report a closed trade — also updates internal counters            |
//+------------------------------------------------------------------+
void PerformanceReporter::ReportTradeClosed(
   ulong ticket, string symbol,
   double entryPrice, double exitPrice, double volume,
   double profit, datetime entryTime, datetime exitTime,
   double commission, ENUM_POSITION_TYPE positionType, double swap)
{
   // v4: the broker history is the single source of truth for closed trades, so the live report and
   // any later reconciliation produce the exact same payload (exact backend deduplication). If the
   // deals are not available yet, the next heartbeat reconciliation queues it.
   ReconcileHistory();
   FlushOutbox();
}

//+------------------------------------------------------------------+
//| Escape free text for a JSON string literal (v4.01)                |
//| v3.20 sent raw broker messages and the backend rejected them with |
//| HTTP 422 "JSON decode" - those alerts were silently lost.         |
//+------------------------------------------------------------------+
string PerformanceReporter::JsonEscape(string value)
{
   StringReplace(value, "\\", "\\\\");
   StringReplace(value, "\"", "\\\"");
   StringReplace(value, "\r", " ");
   StringReplace(value, "\n", " ");
   StringReplace(value, "\t", " ");
   string out = "";
   int n = StringLen(value);
   for(int i = 0; i < n; i++)
   {
      ushort ch = StringGetCharacter(value, i);
      if(ch < 32) continue;                       // drop remaining control characters
      out += ShortToString(ch);
   }
   return out;
}

//+------------------------------------------------------------------+
//| Report a health alert                                             |
//+------------------------------------------------------------------+
void PerformanceReporter::ReportHealthAlert(string problemType, string details, string severity = "high")
{
   string payload = StringFormat(
      "{"
      "\"strategy_id\":\"%s\","
      "\"timestamp\":\"%s\","
      "\"timestamps_in_utc\":true,"
      "\"broker_utc_offset_minutes\":%d,"
      "\"problem_type\":\"%s\","
      "\"details\":\"%s\","
      "\"severity\":\"%s\""
      "}",
      m_strategyId, FormatISODate(TimeCurrent()), (int)((TimeCurrent() - TimeGMT()) / 60),
      JsonEscape(problemType), JsonEscape(details), severity
   );
   SendPostRequest("/alerts", payload);
}

//+------------------------------------------------------------------+
//| Report account capital                                            |
//+------------------------------------------------------------------+
void PerformanceReporter::ReportCapital(double capital, string currency = "USD")
{
   string payload = StringFormat(
      "{"
      "\"strategy_id\":\"%s\","
      "\"account_type\":\"%s\","
      "\"capital\":%.2f,"
      "\"currency\":\"%s\""
      "}",
      m_strategyId,
      (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO) ? "demo" : "real",
      capital, currency
   );
   SendPostRequest("/capital/report", payload);
}

//+------------------------------------------------------------------+
//| Send heartbeat to backend                                         |
//+------------------------------------------------------------------+
void PerformanceReporter::SendHeartbeat()
{
   if(!m_startReported) return;
   m_heartbeatCount++;
   CheckTradePermission();

   // Liveness probe: heartbeats are not queued (a stale heartbeat has no value).
   string payload = StringFormat("{\"strategy_id\":\"%s\",\"reporter_version\":\"%s\",\"queued_events\":%d,\"trade_allowed\":%s}",
                                 m_strategyId, REPORTER_VERSION, PendingEvents(), m_tradeAllowed ? "true" : "false");
   MarkResult(Transmit("/heartbeat", payload), "/heartbeat");

   // Equity samples are timestamped and idempotent (strategy_id, ts): queue them so there are no gaps.
   string equityEvent = StringFormat(
      "{\"event_type\":\"equity\",\"payload\":{\"strategy_id\":\"%s\",\"equity\":%.2f,\"currency\":\"%s\",\"ts\":\"%s\",\"timestamps_in_utc\":true,\"broker_utc_offset_minutes\":%d}}",
      m_strategyId, AccountInfoDouble(ACCOUNT_EQUITY),
      AccountInfoString(ACCOUNT_CURRENCY), FormatISODate(TimeCurrent()),
      (int)((TimeCurrent() - TimeGMT()) / 60)
   );
   Enqueue("/monitor/events", equityEvent);

   // Snapshots describe the present only; replaying an old one would overwrite newer state.
   if(m_connected) ReportPositionSnapshot();

   if(m_heartbeatCount % 10 == 1) ReconcileHistory();
   FlushOutbox(m_connected ? 50 : 1);
}

//+------------------------------------------------------------------+
//| Publish this EA's current positions and account margin snapshot   |
//+------------------------------------------------------------------+
void PerformanceReporter::ReportPositionSnapshot()
{
   if(m_magicNumber <= 0) return;

   string positions = "[";
   int matched = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || PositionGetInteger(POSITION_MAGIC) != m_magicNumber) continue;
      string symbol = PositionGetString(POSITION_SYMBOL);
      double volume = PositionGetDouble(POSITION_VOLUME);
      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double current = PositionGetDouble(POSITION_PRICE_CURRENT);
      double stopLoss = PositionGetDouble(POSITION_SL);
      ENUM_POSITION_TYPE positionType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      ENUM_ORDER_TYPE orderType = positionType == POSITION_TYPE_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      string direction = positionType == POSITION_TYPE_BUY ? "long" : "short";
      double riskAtStop = 0.0;
      bool hasStopRisk = stopLoss > 0 && OrderCalcProfit(orderType, symbol, volume, entry, stopLoss, riskAtStop);
      if(matched > 0) positions += ",";
      positions += StringFormat(
         "{\"ticket\":\"%I64u\",\"symbol\":\"%s\",\"direction\":\"%s\",\"volume\":%.4f,\"entry_price\":%.8f,\"current_price\":%.8f,\"profit\":%.2f,\"swap\":%.2f,\"stop_loss\":%s,\"risk_at_stop\":%s}",
         ticket, symbol, direction, volume, entry, current,
         PositionGetDouble(POSITION_PROFIT), PositionGetDouble(POSITION_SWAP),
         stopLoss > 0 ? DoubleToString(stopLoss, 8) : "null",
         hasStopRisk ? DoubleToString(MathAbs(riskAtStop), 2) : "null"
      );
      matched++;
   }
   positions += "]";

   string payload = StringFormat(
      "{\"event_type\":\"position_snapshot\",\"payload\":{\"strategy_id\":\"%s\",\"magic\":%I64d,\"positions\":%s,\"equity\":%.2f,\"margin_used\":%.2f,\"free_margin\":%.2f,\"currency\":\"%s\",\"timestamp\":\"%s\",\"timestamps_in_utc\":true,\"broker_utc_offset_minutes\":%d}}",
      m_strategyId, m_magicNumber, positions,
      AccountInfoDouble(ACCOUNT_EQUITY), AccountInfoDouble(ACCOUNT_MARGIN),
      AccountInfoDouble(ACCOUNT_MARGIN_FREE), AccountInfoString(ACCOUNT_CURRENCY),
      FormatISODate(TimeCurrent()), (int)((TimeCurrent() - TimeGMT()) / 60)
   );
   MarkResult(Transmit("/monitor/events", payload), "/monitor/events");
}

//+------------------------------------------------------------------+
//| Inactivity monitoring — call on every new bar                     |
//+------------------------------------------------------------------+
void PerformanceReporter::OnBarUpdate(int barsTotal)
{
   if(!m_enableInactivityAlert || m_maxBarsWithoutTrade <= 0) return;

   if(PositionsTotal() > 0)
   {
      m_barsWithoutTrade = 0;
      m_inactivityAlertSent = false;
      return;
   }

   m_barsWithoutTrade++;
   if(m_barsWithoutTrade >= m_maxBarsWithoutTrade && !m_inactivityAlertSent)
   {
      ReportHealthAlert("Inactive strategy",
         StringFormat("No trade generated in the last %d bars.", m_maxBarsWithoutTrade),
         "medium");
      m_inactivityAlertSent = true;
   }
}

//+------------------------------------------------------------------+
//| Report rejected order                                             |
//+------------------------------------------------------------------+
void PerformanceReporter::OnOrderRejected(string orderName, int errorCode, string comment)
{
   ReportHealthAlert("Order rejected",
      StringFormat("Order %s rejected. Error: %d, Comment: %s", orderName, errorCode, comment),
      "high");
}

//+------------------------------------------------------------------+
//| Update equity, peak, daily baseline, max DD. Call on every tick   |
//+------------------------------------------------------------------+
void PerformanceReporter::UpdateEquity()
{
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   if(equity > m_peakEquity)
      m_peakEquity = equity;

   datetime now = TimeCurrent();
   int todayKey = BuildDayKey(now);
   if(todayKey != m_lastDayKey)
   {
      m_lastDayKey = todayKey;
      m_dayStartEquity = equity;
   }

   if(m_peakEquity > 0)
   {
      double totalDD = (m_peakEquity - equity) / m_peakEquity * 100.0;
      if(totalDD > m_maxDrawdownHit)
         m_maxDrawdownHit = totalDD;
   }
}

//+------------------------------------------------------------------+
//| Send push + email alert                                           |
//+------------------------------------------------------------------+
void PerformanceReporter::SendAlert(string message)
{
   SendNotification(message);
   SendMail("Alphaca Capital Strategy Alert", message);
}

//+------------------------------------------------------------------+
//| Computed getters                                                  |
//+------------------------------------------------------------------+
double PerformanceReporter::GetWinRate() const
{
   if(m_totalTrades == 0) return 0.0;
   return (double)m_wins / m_totalTrades * 100.0;
}

double PerformanceReporter::GetProfitFactor() const
{
   if(m_grossLoss <= 0) return (m_grossProfit > 0) ? 99.99 : 0.0;
   return m_grossProfit / m_grossLoss;
}

double PerformanceReporter::GetDailyDD() const
{
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(m_dayStartEquity <= 0) return 0.0;
   return (m_dayStartEquity - eq) / m_dayStartEquity * 100.0;
}

double PerformanceReporter::GetTotalDD() const
{
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(m_peakEquity <= 0) return 0.0;
   return (m_peakEquity - eq) / m_peakEquity * 100.0;
}

//+------------------------------------------------------------------+
