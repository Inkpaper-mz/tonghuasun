'use strict';

const { clamp, round2 } = require('./util');
const INTERVAL_MS = 30000;
const MINUTE_MS = 60000;
const RECENT_BARS = 5;

function scoreStock(market, stock, quote) {
  const state = market.getState(stock.id);
  if (!quote || !state || !Number.isFinite(quote.p) || quote.p <= 0) return null;

  const display = { id: stock.id, name: stock.name };
  if (state.halted) return { ...display, score: null, action: 'halted', factors: [] };
  const bars = market.getBars(stock.id, '1m', 31);
  const firstMinute = market.vtime - market.minuteOfDay * MINUTE_MS;
  const today = bars.filter(bar => bar[0] >= firstMinute && bar[0] < market.vtime);
  if (today.length < 15) return { ...display, score: null, action: 'collecting', factors: [] };

  const recent = today.slice(-RECENT_BARS);
  const baseline = today.slice(0, -RECENT_BARS);
  const reference = baseline[baseline.length - 1][4];
  if (!Number.isFinite(reference) || reference <= 0) return null;

  const movement = Math.abs(recent[recent.length - 1][4] / reference - 1);
  const typicalMove = Math.max(0.001, baseline.reduce((sum, bar) => sum + (bar[1] > 0 ? Math.abs(bar[4] / bar[1] - 1) : 0), 0) / baseline.length);
  const typicalVolume = baseline.reduce((sum, bar) => sum + bar[5], 0) / baseline.length;
  const recentVolume = recent.reduce((sum, bar) => sum + bar[5], 0) / recent.length;
  const volumeRatio = typicalVolume > 0 ? recentVolume / typicalVolume : 0;
  const bid = quote.b?.[0]?.[0] || 0;
  const ask = quote.s?.[0]?.[0] || 0;
  const spread = ask > bid && bid > 0 ? (ask - bid) / quote.p : 0;
  const deviation = state.fair > 0 ? Math.abs(quote.p / state.fair - 1) : 0;
  const largeMove = movement >= Math.max(0.04, 6 * typicalMove);
  const illiquid = !bid || !ask || spread >= 0.008;

  const factors = [
    { label: '5 分钟价格波动', value: pct(movement),
      points: points(movement / Math.max(0.04, 6 * typicalMove), 45) },
    { label: '近 5 分钟量比', value: typicalVolume ? round2(volumeRatio) + '×' : '暂无基准',
      points: points((volumeRatio - 1.25) / 2, 25) },
    { label: '盘口价差', value: !bid || !ask ? '单侧缺档' : pct(spread),
      points: !bid || !ask ? 15 : points(spread / 0.008, 20) },
    { label: '偏离模拟估值', value: pct(deviation), points: points(deviation / 0.2, 10) },
  ];
  const score = factors.reduce((sum, factor) => sum + factor.points, 0);
  const action = score >= 75 && largeMove && (volumeRatio >= 2 || illiquid)
    ? 'review_halt' : score >= 50 ? 'watch' : 'normal';
  return { ...display, score, action, factors };
}

function pct(ratio) { return (ratio * 100).toFixed(2) + '%'; }
function points(value, weight) { return Math.round(clamp(value, 0, 1) * weight); }

/** 每个房间单独计算，使用游戏自身的虚拟分钟与历史行情。 */
function scanRoom(market, quotes, now) {
  const byId = new Map(quotes.map(quote => [quote.i, quote]));
  const stocks = market.stocks.map(stock => scoreStock(market, stock, byId.get(stock.id))).filter(Boolean);
  return { dayIndex: market.dayIndex, updatedAt: now, stocks };
}

module.exports = { INTERVAL_MS, scanRoom };
