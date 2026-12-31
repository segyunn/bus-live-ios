(() => {
  if (location.hostname !== 'chltmddbsbus.vercel.app') return;
  let wasTracking = false, wasGps = false;
  let wasMotion = false;
  const send = value => window.LivBusNative.postMessage(JSON.stringify(value));
  window.__livBusWidgetCopy = code => send({ widgetFavoriteCopy: code });
  window.__livBusWidgetCopied = () => { if (typeof showToast === "function") showToast("위젯용 즐겨찾기 목록을 복사했어요"); };
  const percent = value => (parseFloat(value) || 0) / 100;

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
      if (between) ratio = parseFloat(chevron.style.getPropertyValue('--between-ratio')) || 0.5;
      const kind = ['turn', 'arrive', 'alert', 'target', 'end', 'passed', 'skipped-stop']
        .find(k => dot && dot.classList.contains('dot-' + k));
      return {
        name: fullName(label),
        style: ['passed', 'bold', 'alert', 'skipped-stop'].find(s => label.classList.contains('name-' + s)) || '',
        dot: dot ? (kind || 'stop') : '',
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
    const text = window.__busNotify ? '● 앱 알림 ON' : '⚠ 앱 알림 꺼짐';
    if (badge.textContent === text) return;
    badge.className = badge.className.replace(/\b(hidden|on|warn|err|clickable)\b/g, '').trim() + (window.__busNotify ? ' on' : ' err');
    badge.textContent = text;
    badge.onclick = null;
  }

  const OFF_KEY = 'busLiveOffTrip';
  const tripKey = () => JSON.stringify([state.routeObj?.id, state.pickedVeh, state.targetOrd]);
  const liveButton = document.createElement('button');
  liveButton.type = 'button';
  liveButton.id = 'btn-live-activity';
  liveButton.className = 'btn btn-ghost';
  const paintLiveButton = () => {
    const off = typeof state !== 'undefined' && localStorage.getItem(OFF_KEY) === tripKey();
    const label = off ? '실시간 현황 켜기' : '실시간 현황 끄기';
    if (liveButton.textContent !== label) liveButton.textContent = label;
  };
  liveButton.textContent = '실시간 현황 끄기';
  liveButton.onclick = () => {
    if (localStorage.getItem(OFF_KEY) === tripKey()) localStorage.removeItem(OFF_KEY);
    else localStorage.setItem(OFF_KEY, tripKey());
    paintLiveButton();
    snapshot();
  };
  document.querySelector('#live-view .bottom-actions-row')?.appendChild(liveButton);

  window.__busShowVersion = version => {
    const title = document.querySelector('.app-title-row h1');
    if (!title) return;
    let label = title.querySelector('.bus-app-version');
    if (!label) { label = document.createElement('span'); label.className = 'bus-app-version'; title.appendChild(label); }
    label.textContent = ' 앱 ' + version;
  };
  window.__busShowVersion('1.6.1');
  window.__busBack = () => { if (typeof appBack === 'function') appBack(); };
  window.__androidPoll = () => {
    if (typeof state !== 'undefined' && state.timer && typeof refreshLive === 'function' && !window.__androidRefreshing) {
      window.__androidRefreshing = true;
      Promise.resolve(refreshLive()).finally(() => { window.__androidRefreshing = false; snapshot(); });
    }
  };
  const isRail = () => (state.routeObj?._cityCode || state.routeObj?.city) === 'METRO';
  const soundOn = () => localStorage.getItem('bus_alert_sound') !== 'off';

  function stationNames(name, rail) {
    const markup = rail && typeof stationSub === 'function' ? stationSub(name) : '';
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
    const side = fastData?.doorSide?.(state.routeObj?.raw_no, name, from, toward) || fastData?.doorSide?.(line, name, from, toward);
    const doorSide = side === '왼쪽' || side === '오른쪽' ? side : '';
    const nextLeg = matchesGuide && !(guide.via && guide.i + 1 === guide.viaAfter) ? guide.legs[guide.i + 1] : null;
    const railTransfer = nextLeg?.route?.city === 'METRO';
    let fastTransfer = '', fastExit = '';
    if (railTransfer) {
      // 환승역에서는 빠른 하차 자료를 빠른 환승으로 잘못 안내하지 않아요.
      const exact = typeof railTransferInfo === 'function' ? railTransferInfo(leg, nextLeg) : null;
      const onward = nextLeg.route.stops[nextLeg.a + 1]?.name || nextLeg.route.stops[nextLeg.b]?.name || '';
      const terminal = leg.route.stops.at(-1)?.name || '';
      fastTransfer = positions(exact?.door) || positions(fastData?.transfer?.(line, name, fastLine(nextLeg.route.raw_no), onward, terminal));
    } else {
      fastExit = positions(fastData?.alight?.(line, name, toward));
    }
    return { doorSide, fastExit, fastTransfer, guidanceTarget: name };
  }

  function guidanceParts({doorSide, fastExit, fastTransfer}) {
    return [fastTransfer ? '빠른 환승 ' + fastTransfer : fastExit ? '빠른 하차 ' + fastExit : '',
      doorSide ? '내리는 문 ' + doorSide : ''].filter(Boolean);
  }

  let lastAlarmKey = '', lastGuidanceKey = '';
  function announceStart(rail, boarding, details) {
    const alarmKey = JSON.stringify([state.routeObj?.id, state.alarmMode, state.targetOrd]);
    const guidanceKey = JSON.stringify(details);
    const started = lastAlarmKey !== alarmKey;
    const changed = !started && lastGuidanceKey !== guidanceKey && guidanceParts(details).length > 0;
    if (started || changed) {
      send({ alarmStart: started, guidanceUpdate: changed, boarding, rail, sound: soundOn(), ...details });
    }
    lastAlarmKey = alarmKey;
    lastGuidanceKey = guidanceKey;
  }

  // 알림 배너는 TTS 문장 대신 필요한 항목만 짧게 표시해요.
  function notificationSummary({ target, number, rail, boarding, left, moving, doorSide, fastExit, fastTransfer, guidanceTarget, transferNotice }) {
    const route = rail ? number : number + '번';
    const mode = boarding ? '승차알림' : '하차알림';
    const heading = left === 0 ? '도착' : left === 1 && moving ? '곧 도착' : `${left}개 전`;
    const title = `${target || route} ${heading}`;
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
    if (!tracking && wasTracking) send({ stop: true });
    wasTracking = tracking;
    if (!tracking) { lastAlarmKey = lastGuidanceKey = ''; return; }
    if (!state.routeObj || state.targetOrd == null) return;
    const rail = isRail(), boarding = state.alarmMode === 'BOARD';
    const targetStation = state.stations.find(s => s.ord === state.targetOrd);
    const targetName = targetStation?.name || '';
    const details = targetDetails(rail, boarding, targetName, targetStation);
    if (targetStation) announceStart(rail, boarding, details);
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
    // 순환 열차에는 종점이 없으므로, 종점 칸에 알림을 설정한 역을 보여줘요.
    if (isRail() && state.routeObj?.raw_no === '2호선') {
      if (found.round && targetStation?.name) {
        endpoints = `${found.train || (found.parity === 0 ? '내선순환' : '외선순환')} - ${targetStation.name}`;
      } else if (found.end) {
        endpoints = `${found.end}행`;
      }
    }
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
    const eta = text('#live-main-info .remain-time');
    const { speechTarget, displayTarget } = stationNames(targetName, rail);
    if (rail) diagram.displayTarget = displayTarget;
    const { doorSide, fastExit, fastTransfer, guidanceTarget } = details;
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
    send({ status, live: localStorage.getItem(OFF_KEY) !== tripKey(), number, endpoints, left: Math.max(0, found.diff), rail, eta: eta === '해당 버스의 도착 시간 정보가 아직 없습니다' ? '시간 정보 없음' : eta.replace(' · 급행', ' 급행'),
      key: tripKey(),
      sound: soundOn(),
      alertSteps: [...state.alertSteps],
      checkedAt, stale: !!state.locationStale || (checkedAt > 0 && Date.now() - checkedAt > (rail ? 60000 : 25000)),
      boarding,
      // 길 안내 중이면 승차 도착 뒤에는 하차 알림, 환승역 도착 뒤에는 다음 승차 알림이 이어져요.
      continues: (typeof plainNext === 'function' && !!plainNext()) || (typeof guide !== 'undefined' && !!guide?.shown && !guide.plain
        && (guide.phase === 'wait' || (guide.phase === 'ride' && guide.i < guide.legs.length - 1))),
      target: speechTarget,
      ...notificationSummary({ target: displayTarget, number, rail, boarding, left: Math.max(0, found.diff), moving,
        doorSide, fastExit, fastTransfer, guidanceTarget, transferNotice }),
      moving,
      fastExit: fastTransfer ? "" : fastExit,
      fastTransfer,
      doorSide,
      guidanceTarget,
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
  window.__busNotify = true;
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
          const rail = guideRail(), { displayTarget } = stationNames(stop.name, rail);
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
  if (subway) new MutationObserver(snapshot).observe(subway, { childList: true, subtree: true });
  document.addEventListener('bus-alert-settings', snapshot);
  document.addEventListener('bus-alarm-arrival', snapshot);
  document.addEventListener('bus-alarm-stop', snapshot);
  document.addEventListener('bus-gps-start', snapshot);

  // 화면이 꺼져 있거나 다른 앱을 쓸 때는 안드로이드가 위치를 줄 때마다 이 함수를 불러요.
  let refreshedAt = 0, refreshing = false;
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && typeof state !== 'undefined' && state.timer && typeof refreshLive === 'function' && !refreshing) {
      refreshing = true; refreshedAt = Date.now();
      Promise.resolve(refreshLive()).finally(() => { refreshing = false; snapshot(); });
    }
  });
  window.__busTick = (lat, lon, timestamp, accuracy) => {
    if (typeof state === 'undefined' || !state.timer) return snapshot();
    if (state.trackMode === 'GPS' && (accuracy > 150 || timestamp < state.userFixAt || Date.now() - timestamp > 25000)) return;
    // 부정확한 위치는 화면이 꺼졌을 때 깨우는 데만 쓰고 기록하지 않아요.
    if (accuracy <= 150) {
      if (typeof recordUserPosition === 'function') recordUserPosition({ coords: { latitude: lat, longitude: lon, accuracy }, timestamp });
      else { state.userLat = lat; state.userLon = lon; }
    }
    if (state.trackMode === 'GPS' && typeof refreshLive === 'function') {
      void refreshLive({ cachedOnly: true }).finally(snapshot);
      return;
    }
    // 앞선 조회가 백그라운드에서 멈춰 있으면 20초 뒤에는 다시 시도해요.
    if ((!refreshing || Date.now() - refreshedAt >= 20000) && Date.now() - refreshedAt >= 5000 && typeof refreshLive === 'function') {
      refreshing = true;
      refreshedAt = Date.now();
      refreshLive().finally(() => { refreshing = false; snapshot(); });
    } else {
      snapshot();
    }
  };
})();
