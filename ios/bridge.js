(() => {
  if (location.hostname !== 'chltmddbsbus.vercel.app') return;
  let wasTracking = false, wasGps = false;
  let wasMotion = false;
  const send = value => window.webkit.messageHandlers.livBus.postMessage(value);
  window.__livBusWidgetCopy = code => send({ widgetFavoriteCopy: code });
  window.__livBusWidgetCopied = () => { if (typeof showToast === "function") showToast("위젯용 즐겨찾기 목록을 복사했어요"); };
  const percent = value => (Number(String(value || '').match(/(-?\d+(?:\.\d+)?)\s*%/)?.[1]) || 0) / 100;

  function readDiagram() {
    const track = document.querySelector('#live-subway .subway-track');
    if (!track) return null;
    let bubble = '', crowd = '', crowdColor = '', ratio = 0.5;
    const stationNodes = [...track.querySelectorAll('.st-node')];
    // 중간 종착역 오른쪽의 회색 선 시작점은 애니메이션 여부와 무관하게 읽어요.
    const terminalIndex = stationNodes.findIndex(node => node.querySelector('.st-line-right.line-passed'));
    const terminalGrayStart = terminalIndex >= 0 ? (terminalIndex + 0.5) / stationNodes.length : null;
    // 웹 노선도가 줄을 나누어도 앱에는 원래 정류장 이름을 보내요.
    const fullName = label => {
      const main = label.querySelector('.st-main');
      if (!main) return label.textContent.trim();
      const name = main.dataset.full && main.textContent === main.dataset.cut ? main.dataset.full : main.textContent;
      return [name.trim(), label.querySelector('.st-skip')?.textContent].filter(Boolean).join(' ');
    };
    // DOM 표시뿐 아니라 실제로 설정된 하차역의 순번도 직접 확인해요.
    const alightOrd = state.alarmMode === 'BOARD' && typeof boardingDiagramAlightOrd === 'function'
      ? boardingDiagramAlightOrd() : null;
    const nodes = stationNodes.map(node => {
      const label = node.querySelector('.st-name');
      const dot = node.querySelector('.st-dot');
      const chevron = node.querySelector('.pos-chevron-dot, .pos-chevron-between');
      const tag = node.querySelector('.transit-badge-between, .badge-cur, .badge-arrive');
      if (tag) {
        const span = tag.querySelector('span');
        bubble = [...tag.childNodes].filter(n => n !== span).map(n => n.textContent).join('').trim();
        crowd = span ? span.textContent.trim() : '';
        const rgb = span ? getComputedStyle(span).color.match(/[0-9]+/g) : null;
        crowdColor = rgb ? '#' + rgb.slice(0, 3).map(n => Number(n).toString(16).padStart(2, '0')).join('') : '';
      }
      const between = !!chevron && chevron.classList.contains('pos-chevron-between');
      if (between) {
        const value = parseFloat(chevron.style.getPropertyValue('--between-ratio'));
        ratio = Number.isFinite(value) ? Math.max(0, Math.min(0.99, value)) : 0.5;
      }
      const ord = state.stations?.[Number(node.dataset.i)]?.ord;
      const isAlight = state.alarmMode === 'BOARD' && (dot?.classList.contains('dot-alight') ||
        (alightOrd != null && ord === alightOrd && !dot?.classList.contains('dot-passed') && !dot?.classList.contains('dot-skipped-stop')));
      const kind = isAlight ? 'alight' : ['turn', 'arrive', 'alert', 'target', 'end', 'passed', 'skipped-stop']
        .find(k => dot && dot.classList.contains('dot-' + k));
      return {
        name: fullName(label),
        nameParts: typeof stationNameParts === 'function' ? stationNameParts(fullName(label).replace(/\s*\((?:통과|미정차)\)$/,'')) : null,
        subName: (label.querySelector('.st-diagram-sub')?.dataset.full || label.querySelector('.st-diagram-sub')?.textContent.trim()) ||
          (isRail() && typeof stationSub === 'function' ? stationSub(fullName(label).replace(/\s*\((?:통과|미정차)\)$/,''), typeof metro !== 'undefined' ? metro?.lineOf?.get(state.routeObj.raw_no)?.region || '수도권' : '수도권').replace(/<[^>]*>/g,'').replace(/&nbsp;/g,' ').trim() : ''),
        style: ['passed', 'bold', 'alert', 'skipped-stop'].find(s => label.classList.contains('name-' + s)) || '',
        dot: isAlight ? 'alight' : dot ? (kind || 'stop') : '',
        isAlight: Boolean(isAlight),
        mark: dot ? dot.textContent.trim() : '',
        alertKind: ['arrive', 'alert', 'target'].find(k => dot?.classList.contains('dot-' + k)) || null,
        chevron: chevron ? (between ? 'between' : 'dot') : '',
        left: !!node.querySelector('.st-line-left'),
        right: !!node.querySelector('.st-line-right'),
        gap: !!node.querySelector('.ellipsis-between'),
        count: node.querySelector('.ellipsis-count')?.textContent || '',
        passed: !!dot && dot.classList.contains('dot-passed')
      };
    });
    const passedBar = track.querySelector('.subway-passed-bar');
    const waveBar = track.querySelector('.subway-wave-bar');
    const waveStart = percent(waveBar?.style.left);
    const waveEnd = Math.min(1, waveStart + percent(waveBar?.style.width));
    return { nodes, bubble, crowd, crowdColor, ratio,
      passed: percent(passedBar?.style.width),
      waveEnabled: !!waveBar && !state.locationStale && waveEnd > waveStart,
      waveStart, waveEnd, terminalGrayStart,
      main: state.theme.main, line: state.theme.line };
  }

  // 웹의 백그라운드 알림 표시 대신 앱 알림 상태를 보여줘요.
  function showAppBadge() {
    const badge = document.getElementById('bg-status-badge');
    if (!badge || window.__busNotify === undefined) return;
    const text = window.__busNotify ? '● 앱 알림 ON' : '⚠ 아이폰 알림 꺼짐';
    if (badge.textContent === text) return;
    badge.className = badge.className.replace(/\b(hidden|on|warn|err|clickable)\b/g, '').trim() + (window.__busNotify ? ' on' : ' err');
    badge.textContent = text;
    badge.onclick = null;
  }

  // 웹의 아래 메뉴는 숨기고, 앱이 아이폰 탭 막대를 대신 띄워요.
  const style = document.createElement('style');
  document.documentElement.classList.add('native-app');
  style.textContent = '.bottom-nav{display:none!important}.app{padding-bottom:112px!important}html.native-app{--tabbar:96px}'
    + 'body.has-guide-pill .app{padding-bottom:calc(var(--tabbar) + 68px)!important}'
    // 아이폰 탭 막대의 윗면은 바닥에서 약 90px 이에요.
    // 탭 막대 뒤로 지나가는 글자가 겹쳐 보이지 않게 바탕색으로 흐리게 덮어요. 팝업·입력 중에는 빼요.
    + 'html:not(.bus-covered) body::after{content:"";position:fixed;left:0;right:0;bottom:0;height:112px;z-index:900;pointer-events:none;'
    + 'background:linear-gradient(to top,var(--bg) 80px,color-mix(in srgb,var(--bg) 80%,transparent) 92px,transparent)}';
  // 지도 보기·실시간 현황 끄기 버튼을 같은 너비로 놓아요.
  style.textContent += '#live-view .bottom-actions-row{gap:6px}'
    + '#live-view .bottom-actions-row .btn{flex:1 1 0!important;min-width:0;padding:10px 2px!important;'
    + 'font-size:clamp(.76rem,3.6vw,.86rem)!important;white-space:nowrap}';
  // 앱처럼 길게 눌러도 글자 선택 창이 안 뜨고, 누르면 살짝 눌려요.
  // 뒤로가기와 길찾기 버튼은 앱의 유리 버튼·아래 메뉴가 대신해요. 뒤로가기 자리는 남겨 둬요.
  style.textContent += '#app-back,#app-reset{visibility:hidden!important}.app-title-row>button[onclick*="nav"]{display:none!important}';
  // 버전은 제목 바로 오른쪽에 두고 별도의 줄을 만들지 않아요.
  style.textContent += '.app-title-row h1:has(>.bus-app-version){display:flex;align-items:baseline;gap:8px;white-space:nowrap}'
    + '.bus-app-version{font-size:12px;font-weight:600;color:var(--text-muted);letter-spacing:normal;white-space:nowrap}';
  // iOS 보조 조작부에만 유리 질감. 지도 위 컨트롤·주요 알림 카드의 가독성은 유지합니다.
  style.textContent += 'html.native-app :is(.map-open-btn,.step-arrow-btn,.fav-sq-btn,.fav-toggle-btn){'
    + 'background:color-mix(in srgb,var(--bg,white) 78%,transparent)!important;'
    + '-webkit-backdrop-filter:blur(18px) saturate(160%);backdrop-filter:blur(18px) saturate(160%);'
    + 'box-shadow:inset 0 1px 0 rgba(255,255,255,.68),0 3px 13px rgba(15,23,42,.10);}'
    + 'html.native-app :is(.map-open-btn,.step-arrow-btn,.fav-sq-btn,.fav-toggle-btn):active{transform:scale(.97)}'
    + '@media(prefers-reduced-transparency:reduce){html.native-app :is(.map-open-btn,.step-arrow-btn,.fav-sq-btn,.fav-toggle-btn){-webkit-backdrop-filter:none;backdrop-filter:none;background:var(--bg,white)!important;}}';
  // 두 번 눌러 확대되거나, 입력 칸을 누를 때 화면이 커지지 않게 해요.
  document.querySelector('meta[name="viewport"]')?.setAttribute('content', 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no');
  document.head.appendChild(style);

  // 끈 알림(노선·차량·정류장)은 앱을 다시 열어도 꺼진 채로 둬요.
  const OFF_KEY = 'busLiveOffTrip';
  const tripKey = () => JSON.stringify([state.routeObj?.id, state.pickedVeh, state.targetOrd]);
  const FORCE_OFF_KEY = 'busLiveForceOffAlarm';
  const alarmKeyForIsland = () => JSON.stringify([state.routeObj?.id, state.alarmMode, state.targetOrd]);
  const islandOff = () => localStorage.getItem(OFF_KEY) === tripKey() || localStorage.getItem(FORCE_OFF_KEY) === alarmKeyForIsland();
  let islandCommandPending = false;
  const setIslandButtons = disabled => {
    for (const button of document.querySelectorAll('#set-island-actions button')) button.disabled = disabled;
  };
  const islandAction = action => {
    if (islandCommandPending) return;
    const tracking = typeof state !== 'undefined' && Boolean(state.timer) && !!state.routeObj && state.targetOrd != null;
    if (action === 'forceStop' && tracking) {
      localStorage.setItem(OFF_KEY, tripKey());
      localStorage.setItem(FORCE_OFF_KEY, alarmKeyForIsland());
    } else if (action === 'refresh') {
      localStorage.removeItem(OFF_KEY);
      localStorage.removeItem(FORCE_OFF_KEY);
    }
    islandCommandPending = true;
    setIslandButtons(true);
    paintLiveButton();
    send({ islandAction: action });
  };
  window.__livBusIslandActionDone = action => {
    islandCommandPending = false;
    setIslandButtons(false);
    if (action === 'refresh') {
      snapshot();
      if (typeof state !== 'undefined' && state.timer) {
        showToast('다이나믹 아일랜드를 새로고침했어요');
        if (!state.lastFound && typeof refreshLive === 'function') void refreshLive();
      } else showToast('실행 중인 승차·하차 알림이 없어요');
    } else showToast('다이나믹 아일랜드를 종료했어요');
  };
  const islandSettings = document.createElement('section');
  islandSettings.className = 'card';
  islandSettings.innerHTML = '<h2 class="set-title">다이나믹 아일랜드</h2><div id="set-island-actions" class="set-steps" role="group" aria-label="다이나믹 아일랜드"><button type="button" class="set-step">새로고침</button><button type="button" class="set-step" style="color:var(--danger,#dc2626)">강제 종료</button></div><p class="caption">승차·하차 알림은 계속 유지돼요.</p>';
  const [islandRefresh, islandStop] = islandSettings.querySelectorAll('button');
  islandRefresh.onclick = () => islandAction('refresh');
  islandStop.onclick = () => islandAction('forceStop');
  document.getElementById('tab-settings-view')?.prepend(islandSettings);
  const liveButton = document.createElement('button');
  liveButton.type = 'button';
  liveButton.id = 'btn-live-activity';
  liveButton.className = 'btn btn-ghost';
  const paintLiveButton = () => {
    const off = typeof state !== 'undefined' && islandOff();
    const label = off ? '실시간 현황 켜기' : '실시간 현황 끄기';
    if (liveButton.textContent !== label) liveButton.textContent = label;
  };
  liveButton.textContent = '실시간 현황 끄기';
  liveButton.onclick = () => {
    if (islandOff()) {
      localStorage.removeItem(OFF_KEY);
      localStorage.removeItem(FORCE_OFF_KEY);
    } else localStorage.setItem(OFF_KEY, tripKey());
    paintLiveButton();
    snapshot();
  };
  document.querySelector('#live-view .bottom-actions-row')?.appendChild(liveButton);

  const tap = event => {
    if (event.target.closest('button:not(:disabled), [onclick], label, summary')) send({ haptic: 'light' });
  };
  document.addEventListener('click', tap, true);
  window.__busBack = () => { if (typeof appBack === 'function') { appBack(); reportNav(); } };

  // 탭만 전환합니다. 알림과 실시간 현황 설정은 알림 화면에서 직접 종료할 때까지 유지합니다.
  window.__busTab = tab => {
    switchBottomTab(tab);
    reportNav();
  };
  window.__busShowVersion = version => {
    const title = document.querySelector('.app-title-row h1');
    if (!title || !version) return;
    let tag = title.querySelector('.bus-app-version');
    if (!tag) {
      tag = document.createElement('span');
      tag.className = 'bus-app-version';
      title.appendChild(tag);
    }
    tag.textContent = '앱 ' + version;
  };
  let lastNav = '';
  function reportNav() {
    const board = document.getElementById('nav-tab-board');
    if (!board) return;
    const nav = ['board', 'nav', 'metro', 'settings']
      .find(name => document.getElementById('nav-tab-' + name)?.classList.contains('active')) || 'route';
    // 팝업이나 글자 입력 중에는 메뉴가 가리지 않게 숨겨요.
    const covered = !!document.querySelector('dialog[open], .modal-backdrop:not(.hidden)')
      || !!document.activeElement?.matches('textarea, input:not([type=checkbox]):not([type=radio]):not([type=button])');
    const button = document.getElementById('app-back');
    const back = !!button && !button.disabled && !covered;
    document.documentElement.classList.toggle('bus-covered', covered);
    // 초기화 버튼은 화면에 고정하면 지도 버튼을 가려서, 맨 위에 있을 때만 띄워요.
    const reset = nav !== 'settings' && !covered && window.scrollY < 12 && !!document.getElementById('app-reset');
    const next = [nav, covered, back, reset].join();
    if (next === lastNav) return;
    lastNav = next;
    send({ nav, covered, back, reset });
  }
  new MutationObserver(reportNav).observe(document.body, { subtree: true, attributes: true, attributeFilter: ['class', 'open', 'disabled'] });
  document.addEventListener('focusin', reportNav);
  addEventListener('scroll', reportNav, { passive: true });
  document.addEventListener('focusout', () => setTimeout(reportNav, 50));
  reportNav();

  const isRail = () => (state.routeObj?._cityCode || state.routeObj?.city) === 'METRO';
  const soundOn = () => localStorage.getItem('bus_alert_sound') !== 'off';

  function stationNames(name, rail) {
    const region = typeof metro !== 'undefined' ? metro?.lineOf?.get(state.routeObj?.raw_no)?.region || '수도권' : '수도권';
    const markup = rail && typeof stationSub === 'function' ? stationSub(name, region) : '';
    const sub = markup.replace(/<[^>]*>/g, '').replace(/&nbsp;/g, ' ').trim().replace(/^\(|\)$/g, '');
    return { speechTarget: sub ? `${name}, ${sub}` : name,
      displayTarget: sub ? `${name}(${sub})` : name };
  }

  const fastLine = name => ({수인분당선:'수인분당', 분당선:'수인분당', 경의중앙선:'경의중앙', 경춘선:'경춘', 경강선:'경강',
    우이신설선:'우이신설', 우이신설경전철:'우이신설', 용인경전철:'용인에버라인'}[String(name || '').replace(/\s/g,'')] || String(name || '').replace(/\s/g,''));
  const positions = value => [...new Set((String(value || '').match(/\d+\s*-\s*\d+/g) || []).map(s => s.replace(/\s/g,'')))].join(', ');

  function targetDetails(rail, boarding, targetName, targetStation) {
    const empty = { doorSide: '', fastExit: '', fastTransfer: '', guidanceTarget: '' };
    if (!rail || !targetStation) return empty;
    const fastData = window.LIVBUS_METRO_FAST;
    const activeGuide = typeof guide !== 'undefined' && guide?.shown && !guide.plain &&
      guide.phase === (boarding ? 'wait' : 'ride');
    const leg = activeGuide ? guideLeg() : null;
    const matchesGuide = leg?.route?.id === state.routeObj?.id &&
      leg.route.stops[boarding ? leg.a : leg.b]?.ord === targetStation.ord;
    let exitStation = targetStation;
    if (boarding) {
      const preset = typeof plainNext === 'function' ? plainNext() : null;
      const exitOrd = matchesGuide ? leg.route.stops[leg.b]?.ord : preset?.ord;
      if (!Number.isFinite(exitOrd) || exitOrd <= targetStation.ord) return empty;
      exitStation = state.stations.find(s => s.ord === exitOrd);
      if (!exitStation) return empty;
    }
    const name = exitStation.name;
    const toward = state.stations.find(s => s.ord === exitStation.ord + 1)?.name || name;
    const from = state.stations.find(s => s.ord === exitStation.ord - 1)?.name || '';
    const line = fastLine(state.routeObj?.raw_no);
    // 9호선은 일반·급행과 행선지에 따라 문 방향이 달라요. 모르면 표시하지 않아요.
    const train = typeof metroSelectedTrain === 'function' ? metroSelectedTrain() : null;
    const express = train?.veh_no ? !!train.express : matchesGuide && leg.service ? leg.service === 'express' : undefined;
    const run = { express, terminal: train?.end || '' };
    const side = fastData?.doorSide?.(state.routeObj?.raw_no, name, from, toward, run) || fastData?.doorSide?.(line, name, from, toward, run);
    const doorSide = side === '왼쪽' || side === '오른쪽' ? side : '';
    const nextLeg = matchesGuide && !(guide.via && guide.i + 1 === guide.viaAfter) ? guide.legs[guide.i + 1] : null;
    const railTransfer = nextLeg?.route?.city === 'METRO';
    let fastTransfer = '', fastExit = '';
    if (railTransfer) {
      // 환승역에서는 빠른 하차 자료를 빠른 환승으로 잘못 안내하지 않아요.
      const exact = typeof railTransferInfo === 'function' ? railTransferInfo(leg, nextLeg) : null;
      const onward = nextLeg.route.stops[nextLeg.a + 1]?.name || nextLeg.route.stops[nextLeg.b]?.name || '';
      const terminal = typeof metroSelectedTrain === 'function' ? metroSelectedTrain()?.end || '' : '';
      const regional = typeof railRegionalTransfer === 'function' ? railRegionalTransfer(leg, nextLeg) : '';
      fastTransfer = positions(exact?.door) || positions(regional) || positions(fastData?.transfer?.(line, name, fastLine(nextLeg.route.raw_no), onward, terminal));
    } else {
      const terminal = typeof metroSelectedTrain === 'function' ? metroSelectedTrain()?.end || '' : '';
      fastExit = positions(fastData?.alight?.(line, name, toward, terminal));
    }
    return { doorSide: boarding ? '' : doorSide, fastExit, fastTransfer, guidanceTarget: name };
  }

  function guidanceParts({doorSide, fastExit, fastTransfer}) {
    return [fastTransfer ? '빠른 환승 ' + fastTransfer : fastExit ? '빠른 하차 ' + fastExit : '',
      doorSide ? '내리는 문 ' + doorSide : ''].filter(Boolean);
  }

  let lastAlarmKey = '', lastGuidanceKey = '', startWait = { key: '', at: 0 };
  function announceStart(rail, boarding, details, targetName, count) {
    const alarmKey = JSON.stringify([state.routeObj?.id, state.alarmMode, state.targetOrd]);
    const guidanceKey = JSON.stringify(details);
    const started = lastAlarmKey !== alarmKey;
    // 시작 안내 끝에 「N분, M개 전」을 붙이려고 위치와 도착 시간을 최대 6초 기다려요.
    if (started) {
      if (startWait.key !== alarmKey) startWait = { key: alarmKey, at: Date.now() };
      const ready = count && (count.left <= 3 || Number.isFinite(count.etaSeconds));
      if (!ready && Date.now() - startWait.at < 6000) return;
    }
    const changed = !started && lastGuidanceKey !== guidanceKey && guidanceParts(details).length > 0;
    if (started || changed) {
      // start* 는 음성용, startPlace·startSummary 는 알림 배너용이에요.
      send({ alarmStart: started, guidanceUpdate: changed, boarding, rail, targetName, speechName: stationNames(targetName, rail).speechTarget, sound: soundOn(), ...details,
        guidanceSpeechTarget: stationNames(details.guidanceTarget, rail).speechTarget,
        startPlace: alertPlace(stationNames(targetName, rail).displayTarget, rail),
        ...(started && count ? { startLeft: count.left, startEta: count.etaSeconds, countName: count.name,
          startSummary: count.left > 3 ? remainingLabel(count.left, count.etaSeconds) : '' } : {}) });
    }
    lastAlarmKey = alarmKey;
    lastGuidanceKey = guidanceKey;
  }

  const alertPlace = (name, rail) => rail && name && !name.endsWith('역') ? name + '역' : name;
  const remainingLabel = (left, etaSeconds) => (Number.isFinite(etaSeconds) && etaSeconds > 0
    ? `${Math.max(1, Math.floor(etaSeconds / 60))}분, ` : '') + `${left}개 전`;

  // 알림 배너는 TTS 문장 대신 필요한 항목만 짧게 표시해요.
  function notificationSummary({ target, number, rail, boarding, left, moving, etaSeconds, doorSide, fastExit, fastTransfer, guidanceTarget, transferNotice }) {
    const route = rail ? number : number + '번';
    const mode = boarding ? '승차알림' : '하차알림';
    const heading = left === 0 ? '도착' : left === 1 && Number.isFinite(etaSeconds) && etaSeconds >= 0 && etaSeconds <= 120 ? '곧 도착' : remainingLabel(left, etaSeconds);
    const title = `${alertPlace(target, rail) || route} ${heading}`;
    const parts = [];
    if (left > 1 || (left === 1 && !moving)) return { notificationTitle: title, notificationBody: `${route} ${mode}` };
    const guidance = guidanceParts({doorSide, fastExit, fastTransfer});
    if (boarding && guidance.length && guidanceTarget) parts.push('하차역 ' + guidanceTarget);
    parts.push(...guidance);
    if (!boarding) {
      if (transferNotice) {
        const summary = transferNotice.trim()
          .replace(/(?:으로|로)?\s*환승하세요\./, '')
          .replace(/\s*환승 소요시간은\s*(\d+)분입니다\./, ' · 소요시간 $1분')
          .replace(/\s*승차 알림을 시작합니다\.$/, '');
        if (summary) parts.push('환승 ' + summary);
      }
    }
    if (left === 0) parts.push(!boarding && transferNotice ? '승차알림 시작됨' : mode + ' 종료됨');
    if (!parts.length) parts.push(`${route} ${mode}`);
    return { notificationTitle: title, notificationBody: parts.join(' · ') };
  }

  function targetEta(found, rail, targetStation, targetName) {
    let etaSeconds = null, etaEstimated = false;
    if (rail) {
      // 알림 화면을 열지 않아도 목표역 도착 정보를 받아요. 요청은 역별 캐시로 공유해요.
      if (typeof metroArrivalRows === 'function' && targetName) void metroArrivalRows(targetName);
      const timetable = typeof metroTimetableEta === 'function' ? metroTimetableEta(found.veh_no, state.targetOrd) : null;
      const estimate = !timetable && typeof metroLiveEta === 'function' ? metroLiveEta(found, state.targetOrd) : null;
      const sharedEta = timetable || estimate;
      if (Number.isFinite(sharedEta?.seconds) && sharedEta.seconds >= 0) {
        etaSeconds = sharedEta.seconds;
        etaEstimated = sharedEta.estimated === true;
      } else if (typeof metroRouteArrival !== 'function' && Number.isFinite(estimate?.minutes) && estimate.minutes > 0) {
        // 새 웹 코드가 아직 로드되지 않은 경우만 이전 분 단위 값을 사용해요.
        etaSeconds = estimate.minutes * 60;
        etaEstimated = true;
      }
    } else if (typeof liveEtas !== 'undefined') {
      const stationKey = JSON.stringify([state.routeObj?._cityCode || state.cityCode, state.routeObj.id, targetStation.ord]);
      const entry = liveEtas.get(JSON.stringify([stationKey, found.veh_no]));
      if (entry && Number.isFinite(entry.seconds) && Date.now() - entry.at <= 25000) {
        const seconds = Math.ceil(entry.seconds - (Date.now() - entry.at) / 1000);
        if (seconds >= 0) {
          etaSeconds = seconds;
          etaEstimated = entry.estimated === true;
        }
      }
    }
    return { etaSeconds, etaEstimated };
  }

  let lastSnapshot = "", lastSnapshotAt = 0;
  function sendSnapshot(value) {
    const signature = JSON.stringify(value);
    if (signature === lastSnapshot && Date.now() - lastSnapshotAt < 5000) return;
    lastSnapshot = signature; lastSnapshotAt = Date.now(); send(value);
  }
  function snapshot() {
    if (typeof state === 'undefined') return;
    if (state.timer) { showAppBadge(); paintLiveButton(); }
    const tracking = Boolean(state.timer);
    const gps = tracking && state.trackMode === 'GPS';
    if (gps !== wasGps) send({ gpsTracking: gps });
    wasGps = gps;
    // 지하철 하차 알림 중에만 가속도 센서를 켜요.
    const motion = Boolean(window.MotionFix?.wanted());
    if (motion !== wasMotion) send({ motion });
    wasMotion = motion;
    if (tracking !== wasTracking) send({ trackingActive: tracking });
    if (tracking && !wasTracking) send({ haptic: 'success' });
    if (!tracking && wasTracking) {
      localStorage.removeItem(FORCE_OFF_KEY);
      localStorage.removeItem(OFF_KEY);
      send({ stop: true });
    }
    wasTracking = tracking;
    if (!tracking) { lastAlarmKey = lastGuidanceKey = startWait.key = ''; lastSnapshot = ''; return; }
    if (!state.routeObj || state.targetOrd == null) return;
    const rail = isRail(), boarding = state.alarmMode === 'BOARD';
    const targetStation = state.stations.find(s => s.ord === state.targetOrd);
    const targetName = targetStation?.name || '';
    const details = targetDetails(rail, boarding, targetName, targetStation);
    if (targetStation) {
      const seen = state.lastFound?.veh_no === state.pickedVeh && Number.isFinite(state.lastFound?.diff) ? state.lastFound : null;
      announceStart(rail, boarding, details, targetName, seen && { left: Math.max(0, seen.diff),
        etaSeconds: targetEta(seen, rail, targetStation, targetName).etaSeconds, name: stationNames(targetName, rail).speechTarget });
    }
    if (!state.lastFound || state.lastFound.veh_no !== state.pickedVeh) return;
    const found = state.lastFound;
    const text = sel => document.querySelector(sel)?.textContent?.trim() || '';
    const number = text('#live-header .route-no');
    let endpoints = [...document.querySelectorAll('#live-header .ep-name')].map(e => e.textContent).join(' - ');
    const diagram = readDiagram();
    if (!number || !diagram || !diagram.nodes.length || !Number.isFinite(found.diff)) return;
    // 웹 카드와 같은 상태 문장이에요. 「으로/로」는 웹의 withEuro 가 받침을 보고 정해요.
    const nextStation = state.stations.find(s => s.ord === found.ord + 1);
    const currentStation = state.stations.find(s => s.ord === found.ord);
    const next = nextStation?.name;
    // 지하철은 실제 선택한 열차의 종착역만 표시. 순환은 내·외선만 표시.
    if (rail && typeof metroTrainDestination === 'function') endpoints = metroTrainDestination(found);
    const moving = !!(found.in_transit && next);
    const statusName = moving ? next : currentStation?.name || found.name;
    const statusTail = moving ? `${withEuro(next).slice(next.length)} 이동 중` : '에 정차 중';
    const status = statusName + statusTail;
    diagram.statusName = statusName;
    diagram.statusTail = statusTail;
    diagram.boarding = state.alarmMode === 'BOARD';
    if (isRail() && typeof metroTransferLabels === 'function') {
      const marks = station => metroTransferLabels(station?.sid, state.routeObj.raw_no).map(({line,short}) => ({
        name: short, color: metroColor(line), ink: metroInk(metroColor(line))
      }));
      diagram.statusTransfers = marks(moving ? nextStation : currentStation);
      diagram.targetTransfers = marks(targetStation);
    }
    const checkedAt = found.fetched_at || 0;
    const { etaSeconds, etaEstimated } = targetEta(found, rail, targetStation, targetName);
    const eta = text('#live-main-info .remain-time');
    const { speechTarget, displayTarget } = stationNames(targetName, rail);
    if (rail) diagram.displayTarget = displayTarget;
    const { doorSide, fastExit, fastTransfer, guidanceTarget } = details;
    let transfer = null;
    try {
      if (!boarding && typeof guideTransferBrief === 'function' && guideLeg()?.route?.id === state.routeObj.id) transfer = guideTransferBrief();
    } catch (_) { /* 환승 안내를 만들지 못해도 현재 위치는 계속 전달해요. */ }
    diagram.guidance = guidanceParts(details).join(' · ');
    let arrivalBody = '', transferNotice = '';
    if (!boarding && typeof guide !== 'undefined' && guide?.shown && !guide.plain && guide.phase === 'ride') {
      const leg = guideLeg(), stop = guideTargetStop();
      if (leg?.route?.id === state.routeObj?.id && stop?.name === targetName) {
        arrivalBody = guideArrivalBody({...stop, name: speechTarget});
        transferNotice = guideTransferMessage(stop, true);
      }
    }
    // 지하철은 열차 정보를 15~30초마다 받아서 웹과 같이 60초까지는 최신으로 봐요.
    const journey = typeof guide !== 'undefined' && guide?.shown && !guide.plain ? (guide.nativeJourneyId ||= `${Date.now()}-${Math.random().toString(36).slice(2)}`) : null;
    sendSnapshot({ journey, status, live: !islandCommandPending && !islandOff(), number, endpoints, left: Math.max(0, found.diff), rail, eta: eta === '해당 버스의 도착 시간 정보가 아직 없습니다' ? '시간 정보 없음' : eta.replace(' · 급행', ' 급행'),
      key: tripKey(),
      sound: soundOn(),
      alertSteps: [...state.alertSteps],
      checkedAt, stale: !!state.locationStale || (checkedAt > 0 && Date.now() - checkedAt > (rail ? 60000 : 25000)),
      boarding, etaSeconds, etaEstimated,
      transfer: transfer?.text || '', transferShort: !!transfer?.short, transferAt: transfer?.at || [],
      transferStops: transfer?.stops || [], transferLine: transfer?.line || '', transferColor: transfer?.color || '',
      // 길 안내 중이면 승차 도착 뒤에는 하차 알림, 환승역 도착 뒤에는 다음 승차 알림이 이어져요.
      continues: (typeof plainNext === 'function' && !!plainNext()) || (typeof guide !== 'undefined' && !!guide?.shown && !guide.plain
        && (guide.phase === 'wait' || (guide.phase === 'ride' && guide.i < guide.legs.length - 1))),
      target: speechTarget,
      ...notificationSummary({ target: displayTarget, number, rail, boarding, left: Math.max(0, found.diff), moving, etaSeconds,
        doorSide, fastExit, fastTransfer, guidanceTarget, transferNotice }),
      moving,
      fastExit: fastTransfer ? "" : fastExit,
      fastTransfer,
      doorSide,
      guidanceTarget,
      guidanceSpeechTarget: stationNames(guidanceTarget, rail).speechTarget,
      arrivalBody,
      transferNotice,
      diagram: JSON.stringify(diagram) });
  }

  // 앱이 블루투스 연결 상태를 알려줘요. 안내가 GPS 로 도착을 먼저 알면 앱에도 전해요.
  // 저장한 재생 조건을 먼저 동기화해 첫 안내부터 적용해요.
  const sendAudioOutput = () => send({ audioOutput: localStorage.getItem('bus_audio_output') === 'always' ? 'always' : 'bluetooth' });
  sendAudioOutput();
  document.addEventListener('bus-audio-output', sendAudioOutput);
  const sendSleepAlert = () => send({ sleepAlert: localStorage.getItem('bus_sleep_alert') === 'on' });
  window.__busSleepSupported = true;
  sendSleepAlert();
  document.addEventListener('bus-sleep-alert', sendSleepAlert);
  send({ audioRoute: true });
  // 설정 탭에서 고른 안내 목소리를 앱에 알려요.
  const sendVoice = () => send({ voicePick: localStorage.getItem('bus_voice') || 'yuna' });
  sendVoice();
  document.addEventListener('bus-voice', sendVoice);
  document.addEventListener('bus-voice-preview', () => send({ voicePreview: true }));
  document.addEventListener('bus-arrived', event => {
    const payload = { arrived: true, sound: soundOn(), ...event.detail };
    try {
      if (typeof state !== 'undefined' && state.routeObj && typeof guide !== 'undefined' && guide?.shown && !guide.plain && guide.phase === 'ride') {
        const stop = guideTargetStop();
        if (stop?.name) {
          const rail = guideRail(), { displayTarget, speechTarget } = stationNames(stop.name, rail);
          if (rail && speechTarget !== stop.name) payload.body = guideArrivalBody({...stop, name: speechTarget});
          const targetStation = state.stations?.find(s => s.ord === state.targetOrd);
          const details = targetStation ? targetDetails(rail, false, stop.name, targetStation) : {};
          const transferNotice = guideTransferMessage(stop, true);
          Object.assign(payload, notificationSummary({ target: displayTarget, number: guideLeg().route.raw_no,
            rail, boarding: false, left: 0, moving: false, ...details, transferNotice }));
        }
      }
    } catch (_) { /* 요약에 실패해도 기존 도착 알림은 반드시 전달해요. */ }
    send(payload);
  });
  document.addEventListener('bus-boarded', () => { snapshot(); send({ boarded: true, sound: soundOn() }); });
  setInterval(snapshot, 1000);
  // 앱이 강제로 꺼지면서 남은 실시간 현황은, 다시 열었을 때 알림이 없으면 지워요.
  setTimeout(() => { if (typeof state !== 'undefined' && !state.timer) send({ stop: true }); }, 10000);
  // 도착 직후 웹이 화면을 바꿔도 놓치지 않게, 노선도가 그려지면 바로 읽어요.
  const subway = document.getElementById('live-subway');
  let snapshotQueued = false;
  if (subway) new MutationObserver(() => { if (snapshotQueued) return; snapshotQueued = true; queueMicrotask(() => { snapshotQueued = false; snapshot(); }); }).observe(subway, { childList: true, subtree: true });
  document.addEventListener('bus-alert-settings', snapshot);
  document.addEventListener('bus-alarm-arrival', snapshot);
  document.addEventListener('bus-alarm-stop', snapshot);
  document.addEventListener('bus-gps-start', snapshot);

  // 위치 콜백과 타이머는 동일한 갱신 작업을 공유해요.
  window.__livBusDiagnosticsRequest = () => send({ diagnostics: true });
  let refreshedAt = 0, refreshTask = null;
  window.__busHeartbeat = (force = false) => {
    if (typeof state === 'undefined' || !state.timer || typeof refreshLive !== 'function') return snapshot();
    if (refreshTask || (!force && Date.now() - refreshedAt < 5000)) return snapshot();
    refreshedAt = Date.now();
    const task = Promise.resolve().then(() => refreshLive());
    refreshTask = task;
    task.catch(() => {}).finally(() => { if (refreshTask === task) refreshTask = null; snapshot(); });
  };
  document.addEventListener('visibilitychange', () => { if (!document.hidden) window.__busHeartbeat(true); });
  window.__busTick = (lat, lon, timestamp, accuracy) => {
    if (typeof state === 'undefined' || !state.timer) return snapshot();
    if (accuracy <= 150 && timestamp >= (state.userFixAt || 0) && Date.now() - timestamp <= 25000) {
      if (typeof recordUserPosition === 'function') recordUserPosition({ coords: { latitude: lat, longitude: lon, accuracy }, timestamp });
      else { state.userLat = lat; state.userLon = lon; }
    }
    if (state.trackMode === 'GPS' && accuracy <= 150 && typeof refreshLive === 'function') {
      void refreshLive({ cachedOnly: true }).catch(() => {}).finally(snapshot);
    } else window.__busHeartbeat();
  };
})();
