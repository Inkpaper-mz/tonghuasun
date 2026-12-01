import { clear, confirmBox, el, escapeHtml, fmtNum, round2, uid } from '../util.js';

export function buyOrderCost(price, qty, fee = {}) {
  const amount = round2(round2(price) * qty);
  return round2(amount + round2(Math.max(amount * (fee.commissionRate ?? 0.00025),
    fee.commissionMin ?? 5) + amount * (fee.transferFee ?? 0.00001)));
}

export function affordableBuyQuantity(cash, price, lot, fee) {
  if (!Number.isFinite(cash) || !Number.isFinite(price) || price < 0.01 || lot < 1 || cash <= 0) return 0;
  let low = 0;
  let high = Math.floor(cash / (round2(price) * lot));
  if (!Number.isSafeInteger(high)) return 0;
  while (low < high) {
    const middle = low + Math.ceil((high - low) / 2);
    if (buyOrderCost(price, middle * lot, fee) <= cash + 1e-9) low = middle;
    else high = middle - 1;
  }
  return low * lot;
}

export function planSectorOrders(state, sector, budget) {
  const fee = state.config?.fee;
  const members = [...state.stocks.values()].filter(stock => stock.sector === sector)
    .sort((a, b) => a.id.localeCompare(b.id)).map(stock => {
      const quote = state.quotes.get(stock.id);
      const price = round2(quote?.s?.[0]?.[0]);
      const reason = quote?.halted ? '停牌' :
        price <= 0 || (quote?.limitUp > 0 && price > quote.limitUp) ||
        (quote?.limitDown > 0 && price < quote.limitDown) ? '暂无有效卖一' : '';
      return { id: stock.id, name: stock.name, price, reason };
    });
  const eligible = members.filter(row => !row.reason).length;
  const allocation = eligible > 0 && Number.isFinite(budget) ? budget / eligible : 0;
  return members.map(row => {
    const lot = state.stocks.get(row.id).lotSize || state.config?.lotSize || 100;
    const qty = row.reason ? 0 : affordableBuyQuantity(allocation, row.price, lot, fee);
    return { ...row, qty, cost: qty ? buyOrderCost(row.price, qty, fee) : 0,
      reason: row.reason || (qty ? '' : '分配金额不足一手') };
  });
}

export function createSectorPurchase(host, ctx) {
  const { state } = ctx;
  const sector = el('select', { class: 'select', 'aria-label': '板块' });
  const budget = el('input', { class: 'input', type: 'number', min: '0.01', step: '0.01',
    placeholder: '模拟预算（元）', 'aria-label': '模拟预算（元）' });
  const all = el('button', { class: 'btn', type: 'button', text: '全部预算' });
  const preview = el('button', { class: 'btn', type: 'button', text: '预览委托' });
  const buy = el('button', { class: 'btn btn-buy', type: 'button', text: '确认买入' });
  const cashLabel = el('div', { class: 'dim' });
  const detail = el('div', { class: 'tr-sector-preview', 'aria-live': 'polite' });
  host.append(el('div', { class: 'tr-sector-controls' }, sector, budget, all, preview, buy), cashLabel, detail);

  let rows = [];
  let previewMatch = null;
  let sectorSignature = null;
  let busy = false;
  let destroyed = false;
  const cash = () => Number(state.account?.available ?? state.account?.cash) || 0;
  const canTrade = () => !destroyed && !!state.match && state.connected &&
    !state.marketState?.paused && !state.marketState?.break?.active;
  const validBudget = () => Number.isFinite(budget.valueAsNumber) &&
    budget.valueAsNumber > 0 && budget.valueAsNumber <= cash() + 1e-9;
  const orders = () => rows.filter(row => row.qty > 0);
  const totalCost = () => round2(rows.reduce((sum, row) => sum + row.cost, 0));

  function invalidate() {
    rows = [];
    previewMatch = null;
    clear(detail);
    update();
  }

  function update() {
    const sectors = [...new Set([...state.stocks.values()].map(stock => stock.sector).filter(Boolean))].sort();
    const signature = sectors.join('|');
    if (signature !== sectorSignature) {
      sectorSignature = signature;
      const selected = sector.value;
      sector.replaceChildren(el('option', { value: '', text: '选择板块' }),
        ...sectors.map(name => el('option', { value: name, text: name })));
      sector.value = sectors.includes(selected) ? selected : '';
    }
    const text = `可用模拟资金 ${fmtNum(cash(), 2)} 元 · 可交易成分股等额分配，按卖一价计算整手和费用`;
    if (cashLabel.textContent !== text) cashLabel.textContent = text;
    all.disabled = busy || cash() <= 0;
    sector.disabled = budget.disabled = busy;
    preview.disabled = busy || !canTrade() || !validBudget() || !sector.value;
    buy.disabled = preview.disabled || !orders().length || totalCost() > cash() + 1e-9;
  }

  function selectSector(name) {
    update();
    if ([...sector.options].some(option => option.value === name)) {
      sector.value = name;
      invalidate();
    }
  }

  sector.onchange = invalidate;
  budget.oninput = invalidate;
  all.onclick = () => { budget.value = cash().toFixed(2); invalidate(); };
  preview.onclick = () => {
    if (preview.disabled) return;
    rows = planSectorOrders(state, sector.value, budget.valueAsNumber);
    previewMatch = state.match.id;
    clear(detail);
    detail.append(el('div', { class: 'dim', text:
      `${orders().length}/${rows.length} 只可提交 · 预计冻结 ${fmtNum(totalCost(), 2)} 元 · 未分配 ${fmtNum(Math.max(0, budget.valueAsNumber - totalCost()), 2)} 元` }));
    for (const row of rows) {
      detail.append(el('div', { class: 'tr-sector-row' },
        el('span', { text: `${row.name} ${row.id}` }),
        el('span', { text: row.reason || `${fmtNum(row.price, 2)} 元 × ${row.qty} 股 · ${fmtNum(row.cost, 2)} 元` })));
    }
    update();
  };
  buy.onclick = async () => {
    if (buy.disabled) return;
    const batch = orders();
    const match = previewMatch;
    const total = totalCost();
    busy = true;
    update();
    try {
      const approved = await confirmBox({
        title: `确认买入 ${sector.value} 板块`, danger: 'buy', okText: '提交模拟委托',
        body: escapeHtml(`提交 ${batch.length} 笔模拟限价买单，预计冻结 ${fmtNum(total, 2)} 元。各笔独立撮合，可能部分成交或挂单。`),
      });
      if (!approved || destroyed) return;
      if (!canTrade() || state.match?.id !== match || !validBudget() || total > cash() + 1e-9 ||
          batch.some(row => {
            const quote = state.quotes.get(row.id);
            return !quote || quote.halted || (quote.limitUp > 0 && row.price > quote.limitUp) ||
              (quote.limitDown > 0 && row.price < quote.limitDown);
          })) {
        invalidate();
        ctx.toast('对局、资金或行情已变化，请重新预览。', 'warn');
        return;
      }
      let submitted = 0;
      for (const row of batch) {
        if (!canTrade() || state.match?.id !== match) break;
        const sent = ctx.net.send('order:place', {
          stockId: row.id, price: row.price, qty: row.qty, side: 'buy', type: 'limit', reqId: uid('sector'),
        });
        if (sent === false) break;
        submitted += 1;
        await new Promise(resolve => setTimeout(resolve, 80));
      }
      if (!destroyed) {
        invalidate();
        ctx.toast(`已发送 ${submitted}/${batch.length} 笔模拟委托，结果可在「委托」查看。`, submitted === batch.length ? 'info' : 'warn');
      }
    } finally {
      busy = false;
      if (!destroyed) update();
    }
  };
  return { update, selectSector, destroy() { destroyed = true; } };
}
