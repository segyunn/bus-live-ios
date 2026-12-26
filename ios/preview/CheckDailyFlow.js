// 가상 아이폰의 새 앱에서만 실행합니다. 서울 노선은 웹앱의 자료, 버스 위치와 시간은 재현용입니다.
(async () => {
  const check = (ok, label) => { if (!ok) throw new Error(label); };
  const waitFor = async (test, label) => {
    for (let i = 0; i < 100; i++) {
      if (test()) return;
      await new Promise(resolve => setTimeout(resolve, 80));
    }
    throw new Error(label);
  };
  const el = selector => document.querySelector(selector);
  const click = selector => { check(el(selector), selector); el(selector).click(); };
  await initDone;
  const version = el('.app-title-row .bus-app-version');
  const title = el('.app-title-row h1 button');
  check(version && title, '앱 이름과 버전 표시');
  const labelBox = version.getBoundingClientRect(), titleBox = title.getBoundingClientRect();
  check(labelBox.width > 0 && labelBox.left > titleBox.right && labelBox.top >= titleBox.top && labelBox.bottom <= titleBox.bottom,
    '제목 오른쪽 한 줄에 버전 표시');
  const header = el('.app-title-row'), height = header.getBoundingClientRect().height;
  version.hidden = true;
  check(header.getBoundingClientRect().height === height, '버전 표시에 별도 줄 없음');
  version.hidden = false;
  const { id, raw_no, name, route_type, stops } = (await navLoadCity('SEOUL')).find(r => r.raw_no === '340');
  const stations = stops.map(s => ({ ...s, st_id: s.id, node_id: 'SEB' + s.id, ars_id: s.ars, display_no: s.ars }));
  const from = stations[20], to = stations[30];
  let offset = 4, offline = false;
  window.navRegionsAt = async () => ['SEOUL'];
  window.apiWithTimeout = async ({action}) => {
    if (action === 'stations') return { items: stations };
    if (action === 'stopArrivals') return { items: [{routeId: id, rem: 4, sec: 312}] };
    if (action === 'buspos') {
      if (offline) throw new Error('통신 끊김 테스트');
      const stop = stations[20 - offset];
      return {items: [{...stop, veh_no: '가1001', sttn_name: stop.name, in_transit: false}]};
    }
    return { items: [] };
  };
  navSetPoint('from', from);
  navSetPoint('to', to);
  __busTab('nav');
  click('#commute-save');
  click('.commute-reverse');
  await waitFor(() => nav.results.length && nav.from.lat === to.lat && nav.to.lon === from.lon, '반대 방향 검색');
  check(navCommutes().length === 1 && el('#commute-save').disabled, '중복 저장 방지');
  click('.commute-delete');
  check(!navCommutes().length, '출퇴근길 삭제');
  click('.toast.with-undo button');
  check(navCommutes().length === 1, '삭제 취소');
  saveBoardFavorites([{...from, _cityCode: 'SEOUL', routes: [{id, raw_no, name, route_type}]}]);
  __busTab('board');
  await waitFor(() => el('.favorite-left')?.textContent === '4개 전', '즐겨찾기 도착 정보');
  click('.board-favorite-route');
  await waitFor(() => state.lastFound?.diff === 4 && state.alarmMode === 'BOARD', '승차 알림');
  click('#pill-1');
  click('#pill-3');
  const timer = state.timer, at = state.lastFound.fetched_at;
  __busTab('nav');
  check(el('#guide-pill').offsetWidth > 0 && state.timer === timer, '탭 이동 중 알림 유지');
  click('#guide-pill');
  check(el('#live-view').offsetWidth > 0 && state.alertSteps.join() === '2', '알림 시점과 복귀');
  offline = true;
  await refreshLive();
  check(state.locationStale && state.lastFound.fetched_at === at, '마지막 확인 시각');
  offline = false;
  offset = 1;
  await refreshLive();
  check(!state.locationStale && state.lastFound.diff === 1, '통신 복구');
  click('.guide-go');
  check(el('#target-modal').open && el('#modal-title').textContent === '하차 알림 설정', '하차 정류장 선택');
  renderModalStationList(to.name);
  click('#modal-station-list .tl-bell');
  await waitFor(() => state.alarmMode === 'ALIGHT' && state.targetOrd === to.ord && state.lastFound?.diff === 11, '하차 전환');
  click('#btn-alarm-stop');
  check(!state.timer && !localStorage.getItem(STORE_SESSION), '알림 종료');
  __busTab('board');
  return 'OK';
})().catch(error => String(error)).then(dailyCheck => window.webkit.messageHandlers.busLive.postMessage({dailyCheck}));
