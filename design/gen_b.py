import json,re,datetime
exec(open('gen.py').read().split("A=ROOT+")[0].split("LOGIC = r'''")[0])
src=open('gen.py').read()
data=src[src.index('const M = ('):src.index('const SPLITS')]
LOGIC=r'''
const M2 = DATA_PLACEHOLDER
''' 
LOGIC = data + r'''
const SPLITS = ['Ludzie','Powiadomienia','Newslettery'];
const FOLDERS = ['Odłożone','Zaplanowane','Szkice','Wysłane'];
const ACCS = [['all','Wszystkie'],['praca','praca'],['prywatne','prywatne'],['projekt','projekt']];
const TINT = {praca:'#75602C',prywatne:'#8C4A74',projekt:'#456B50'};
const WORKER = {praca:true,prywatne:true,projekt:false};
const TIMES = {snooze:[['Później dzisiaj','18:00'],['Jutro','pon. 28 gru, 8:00'],['W weekend','sob. 2 sty, 9:00'],['Za tydzień','pon. 4 sty, 8:00']],later:[['Dzisiaj wieczorem','18:00'],['Jutro rano','pon. 28 gru, 8:00'],['W weekend','sob. 2 sty, 9:00'],['Za tydzień','pon. 4 sty, 8:00']]};
const DOT = {all:'@ink2',praca:'@dp',prywatne:'@dq',projekt:'@dr'};
const OLDER = [['Marta Zielińska','pon.','Wysłałam im naszą wersję umowy.'],['Ja','pon.','Dzięki, daj znać, gdy odpiszą.'],['Marta Zielińska','wt.','Odpisali, że przeglądają z prawnikami.'],['Ja','wt.','W porządku.'],['Marta Zielińska','śr.','Jeszcze bez odpowiedzi, przypomnę jutro.']];
const GRAD = @GRAD;
const THREADS = {
 1:[['Marta Zielińska','pon.','Wysłałam im naszą wersję umowy. Daję im czas do środy na uwagi.'],['Ja','pon.','Dzięki. Daj znać, gdy odpiszą, zwłaszcza w sprawie wypowiedzenia.']],
 2:[['Tomek Wrona','pon.','Kto ma ochotę na narty w lutym? Szukam domu.'],['Ja','pon.','Jestem zainteresowany, zależy od terminu.'],['Babcia Halina','wt.','Ja nie jadę, ale zrobię wam pierogi na drogę.'],['Tomek Wrona','śr.','Mam dwie opcje, jutro wyślę szczegóły.']],
 3:[['Ja','wczoraj','Rotuję klucz o 22:00. Nowy jest już w sejfie, stary wyłączę dziesięć minut później.']],
 4:[['Joanna Lis','10 gru','Pierwsza wersja harmonogramu w załączniku.'],['Ja','11 gru','Brakuje okna na testy penetracyjne.'],['Piotr Sowa-Konstantynowicz','14 gru','Dodałem tydzień na testy.'],['Marta Zielińska','16 gru','Prawnie bez uwag.'],['Ja','18 gru','Czy bezpieczeństwo to widziało?'],['Piotr Sowa-Konstantynowicz','21 gru','Wysłałem im dzisiaj, czekam na uwagi.']],
 7:[['Joanna Lis','17 gru','Niedługo będę zbierać urlopy, zacznijcie planować.']]
};
const fold = s => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/ł/g,'l');
class Component extends DCLogic {
  state = Object.assign({acc:'all',box:'Ludzie',sel:null,loc:{},until:{},extra:[],read:[],marked:[],toast:null,cmd:false,q:'',cmdi:0,search:null,reply:false,text:'',compose:null,picker:null,open:{},all:false,older:false,sidebar:true,single:false,showThread:false,add:null,worker:false,problem:null,imgs:false,ai:false,saved:false}, @SEED);
  rootEl = null; els = {};
  setRoot = el => { this.rootEl = el; };
  ref(k) { if (!this.refs2) this.refs2 = {}; if (!this.refs2[k]) this.refs2[k] = el => { this.els[k] = el; }; return this.refs2[k]; }
  componentDidMount() { this.after(); }
  componentDidUpdate() { this.after(); }
  componentWillUnmount() { clearTimeout(this.tr); clearTimeout(this.tt); }
  after() {
    const s = this.state;
    const layer = s.add ? 'add' : s.picker ? 'picker' : s.cmd ? 'cmd' : s.compose ? 'compose' : s.reply ? 'reply' : s.search !== null ? 'search' : '';
    if (this.layer === undefined) this.layer = layer;
    else if (layer !== this.layer) {
      const from = this.layer;
      this.layer = layer;
      const id = {cmd:'q',compose:'to',search:from?null:'sq',reply:'ta'}[layer];
      setTimeout(() => { if (this.sf) return; const el = id && this.els[id]; if (el && el.isConnected) el.focus({preventScroll:true}); else if (this.rootEl) this.rootEl.focus({preventScroll:true}); }, 0);
    }
    
    const c = this.cur(), id = c ? c.id : null;
    if (id !== this.seen) { this.seen = id; clearTimeout(this.tr); if (id && s.sel !== null && c.unread && !s.read.includes(id) && !s.compose && !s.add && !(s.single && !s.showThread)) this.tr = setTimeout(() => this.setState(p => ({read:p.read.concat(id)})), 1000); }
    if (s.toast !== this.seenToast) { const first = this.seenToast === undefined; this.seenToast = s.toast; clearTimeout(this.tt); if (s.toast && !first) this.tt = setTimeout(() => this.setState({toast:null}), s.toast.ms); }
  }
  openSearch(text = '') { this.sf = true; this.setState({search:text,marked:[],cmd:false,q:'',sel:null,reply:false}); setTimeout(() => { const el = this.els.sq; if (el && el.isConnected) el.focus({preventScroll:true}); setTimeout(() => { this.sf = false; }, 0); }, 0); }
  focusBack() { setTimeout(() => { if (this.sf) return; const s = this.state; const el = s.compose ? this.els.to : s.reply ? this.els.ta : this.rootEl; if (el && el.isConnected) el.focus({preventScroll:true}); }, 0); }
  all() { return MAILS.concat(this.state.extra); }
  where(m, s = this.state) { return s.loc[m.id] || m.split; }
  inAcc(m, a) { return a === 'all' || m.acc === a; }
  count(box, acc = this.state.acc) { return this.all().filter(m => this.where(m) === box && this.inAcc(m, acc)).length; }
  list() {
    const s = this.state;
    if (s.search !== null) { const q = fold(s.search.trim()); return q ? this.all().filter(m => fold(m.from+' '+m.subj+' '+m.body.join(' ')).includes(q)) : []; }
    return this.all().filter(m => this.where(m) === s.box && this.inAcc(m, s.acc));
  }
  cur() { const l = this.list(); return l.find(m => m.id === this.state.sel) || l[0] || null; }
  quiet() { return {cmd:false,q:'',reply:false,text:'',picker:null,older:false,open:{},all:false,imgs:false}; }
  go(box, acc = this.state.acc) { this.setState({...this.quiet(),box,acc,search:null,marked:[],sel:null,showThread:false}); this.focusBack(); }
  pick(id) { this.setState(p => ({...this.quiet(),sel:id,showThread:true,read:p.read.concat(id)})); this.focusBack(); }
  move(d) { const l = this.list(), c = this.cur(); if (!c) return; const n = l[Math.max(0,Math.min(l.length-1,l.indexOf(c)+d))]; this.setState({...this.quiet(),sel:n.id}); }
  targets() { const l = this.list(), m = l.filter(x => this.state.marked.includes(x.id)); return m.length ? m : this.cur() ? [this.cur()] : []; }
  relocate(to, msg, when) {
    const t = this.targets(); if (!t.length) return;
    const l = this.list(), i = l.findIndex(x => x.id === t[0].id), rest = l.filter(x => !t.includes(x)), n = rest[Math.min(i, rest.length-1)];
    const prev = {loc:this.state.loc,until:this.state.until};
    this.setState(p => { const loc = {...p.loc}, until = {...p.until}; t.forEach(m => { loc[m.id] = to; if (when) until[m.id] = when; }); return {...this.quiet(),loc,until,marked:[],sel:n?n.id:null,showThread:p.showThread&&!!n,toast:{msg:t.length>1?msg+' ('+t.length+')':msg,undo:prev,ms:6000}}; });
    this.focusBack();
  }
  archive() { this.relocate('Archiwum','Zarchiwizowano'); }
  markRead() { const ids = this.targets().map(m => m.id); this.setState(p => ({read:p.read.concat(ids),marked:[]})); this.focusBack(); }
  mark() { const c = this.cur(); if (!c) return; this.setState(p => ({marked:p.marked.includes(c.id)?p.marked.filter(x => x!==c.id):p.marked.concat(c.id)})); }
  openPicker(kind) { if (kind === 'snooze' && (!this.cur() || this.editable(this.cur()))) return; if (kind === 'later' && !this.canSend()) return; this.setState({picker:{kind,i:0},cmd:false,q:''}); }
  choose(i) {
    const p = this.state.picker; if (!p) return; const t = TIMES[p.kind][i]; const when = t[0].toLowerCase()+', '+t[1];
    if (p.kind === 'snooze') { this.setState({picker:null}); this.relocate('Odłożone','Wróci: '+when,when); }
    else { this.setState({picker:null}); this.send(when); }
  }
  draft() { const s = this.state; if (s.compose) return s.compose; const c = this.cur(); return s.reply && c ? {from:c.acc,to:c.from,subj:'Re: '+c.subj,body:s.text,re:c.id} : null; }
  canSend() { const d = this.draft(); return !!d && !!d.to.trim() && !!(d.body.trim() || d.subj.trim()); }
  add(d, split, time) { this.nid = (this.nid || 100) + 1; return {id:this.nid,d,from:'Do: '+(d.to||'brak adresata'),to:d.to,acc:d.from,split,time,unread:false,subj:d.subj||'(bez tematu)',older:0,sum:'',draft:'',body:[d.body||' ']}; }
  send(when) {
    const d = this.draft(); if (!this.canSend()) { this.setState({saved:true}); return; }
    const prev = {loc:this.state.loc,until:this.state.until,extra:this.state.extra,compose:this.state.compose,reply:this.state.reply,text:this.state.text,sel:this.cur()&&this.cur().id};
    const item = this.add(d, when?'Zaplanowane':'Wysłane', when||'teraz');
    this.setState(p => ({extra:p.extra.concat(item),compose:null,reply:false,text:'',toast:{msg:when?'Wyjdzie: '+when:'Wysyłam…',undo:prev,ms:10000}}));
    this.focusBack();
  }
  editable(m) { return !!m && !!m.d && ['Szkice','Zaplanowane'].includes(this.where(m)); }
  edit() { const c = this.cur(); if (!this.editable(c)) return; this.setState(p => ({...this.quiet(),compose:{...c.d},extra:p.extra.filter(x => x.id !== c.id),sel:null,toast:null,saved:false})); }
  closeCompose() {
    const d = this.state.compose; if (!d) return;
    if (d.to.trim() || d.subj.trim() || d.body.trim()) { const prev = {extra:this.state.extra,compose:d}; const item = this.add(d,'Szkice','teraz'); this.setState(p => ({compose:null,extra:p.extra.concat(item),toast:{msg:'Zapisano szkic',undo:prev,ms:6000}})); }
    else this.setState({compose:null});
    this.focusBack();
  }
  undo() { const t = this.state.toast; if (!t) return; this.setState({...t.undo,toast:null}); this.focusBack(); }
  expandAll() { const all = !this.state.all; this.setState({all,older:all,open:{}}); this.focusBack(); }
  openCompose() { const a = this.state.acc; this.setState({...this.quiet(),compose:{from:a==='all'?'praca':a,to:'',cc:'',subj:'',body:''},saved:false,search:null}); }
  openReply() { if (this.cur() && !this.editable(this.cur())) { this.setState({reply:true,showThread:true,cmd:false,q:''}); this.focusBack(); } }
  esc() {
    const s = this.state;
    if (s.picker) this.setState({picker:null}); else if (s.cmd) this.setState({cmd:false,q:''}); else if (s.compose) return this.closeCompose(); else if (s.add) this.setState({add:null}); else if (s.reply) this.setState({reply:false}); else if (s.marked.length) this.setState({marked:[]}); else if (s.search !== null) this.setState({search:null,sel:null}); else if (s.showThread) this.setState({showThread:false});
    this.focusBack();
  }
  commands() {
    const all = [['Nowa wiadomość','C',() => this.openCompose()],['Archiwizuj','E',() => this.archive()],['Odłóż…','H',() => this.openPicker('snooze')],['Odpowiedz','R',() => this.openReply()],['Rozwiń lub zwiń cały wątek','O',() => this.expandAll()],['Zaznacz','X',() => this.mark()],['Szukaj w poczcie','/',() => this.openSearch()],['Pokaż lub ukryj pasek boczny','[',() => this.setState(p => ({sidebar:!p.sidebar}))],['Dodaj konto','',() => this.setState({add:'start'})],
      ...SPLITS.concat(FOLDERS).map((n,i) => ['Przejdź do: '+n, i<3?String(i+1):'', () => this.go(n)]),...ACCS.map(a => ['Konto: '+a[1],'',() => this.go(this.state.box,a[0])])];
    const q = fold(this.state.q.trim());
    const raw = this.state.q.trim(), hit = all.filter(c => fold(c[0]).includes(q));
    return raw ? hit.concat([['Szukaj w poczcie: '+raw,'',() => this.openSearch(raw)]]) : hit;
  }
  key = e => {
    const s = this.state, typing = /INPUT|TEXTAREA/.test(e.target.tagName), k = e.key.toLowerCase(), mod = e.metaKey || e.ctrlKey, stop = () => e.preventDefault();
    if (mod && k === 'k') { stop(); this.setState({cmd:!s.cmd,q:'',cmdi:0,picker:null}); if (s.cmd) this.focusBack(); return; }
    if (k === 'escape') { stop(); this.esc(); return; }
    if (s.picker) { stop(); const n = TIMES[s.picker.kind].length; if (k==='arrowdown'||k==='j') this.setState({picker:{...s.picker,i:(s.picker.i+1)%n}}); else if (k==='arrowup'||k==='k') this.setState({picker:{...s.picker,i:(s.picker.i+n-1)%n}}); else if (k==='enter') { this.choose(s.picker.i); this.focusBack(); } else if (+k>=1 && +k<=n) { this.choose(+k-1); this.focusBack(); } return; }
    if (s.cmd) { const n = this.commands().length; if (k==='arrowdown'||k==='arrowup') { stop(); if (n) this.setState({cmdi:(s.cmdi+(k==='arrowdown'?1:n-1))%n}); } else if (k==='enter') { stop(); const c = this.commands()[s.cmdi]; if (c) { this.setState({cmd:false,q:''}); c[2](); } } return; }
    if (s.add) return;
    if (mod && k === 'enter') { stop(); if (s.compose || s.reply) e.shiftKey ? this.openPicker('later') : this.send(); return; }
    if (s.search !== null && e.target === this.els.sq && (k==='enter'||k==='arrowdown')) { stop(); this.rootEl.focus(); return; }
    if (typing || s.compose || mod || e.altKey) return;
    const act = {o:() => this.expandAll(),j:() => this.move(1),k:() => this.move(-1),arrowdown:() => this.move(1),arrowup:() => this.move(-1),e:() => this.archive(),h:() => this.openPicker('snooze'),r:() => this.openReply(),c:() => this.openCompose(),x:() => this.mark(),z:() => this.undo(),'/':() => this.openSearch(),'[':() => this.setState({sidebar:!s.sidebar}),'1':() => this.go(SPLITS[0]),'2':() => this.go(SPLITS[1]),'3':() => this.go(SPLITS[2])}[k];
    if (k === 'enter' && e.target === this.rootEl && this.cur()) { stop(); if (this.editable(this.cur())) this.edit(); else this.pick(this.cur().id); return; }
    if (act) { stop(); act(); }
  }
  renderVals() {
    const s = this.state, l = this.list(), c = this.cur(), marked = l.filter(m => s.marked.includes(m.id));
    const unread = m => m.unread && !s.read.includes(m.id);
    const item = (on,n) => ({on:on?'true':'false',bg:on?'@cur':'transparent',w:on?600:500,shadow:on?'@sh1':'none'});
    const box = n => ({name:n,count:this.count(n)||'',...item(s.search===null && s.box===n),go:() => this.go(n)});
    const items = c ? (THREADS[c.id]||[]).map(o => ({from:o[0],time:o[1],body:[o[2]]})).concat([{from:c.from.replace('Do: ',''),time:c.time,body:c.body,main:true}], s.extra.filter(x => x.d && x.d.re === c.id && this.where(x) === 'Wysłane').map(x => ({from:'Ja',time:x.time,body:x.body}))) : [];
    const n = items.length, folded = n > 4 && !s.older;
    const msgs = items.map((o,i) => { const open = s.open[i] !== undefined ? s.open[i] : (s.all || i === n-1); return {i,show:!folded || i === 0 || i >= n-2, gap:folded && i === 1, gapText:(n-3)+((n-3)%10>=2&&(n-3)%10<=4&&((n-3)%100<10||(n-3)%100>20)?' wcześniejsze wiadomości':n-3===1?' wcześniejsza wiadomość':' wcześniejszych wiadomości'), expand:() => this.setState({older:true}),
      from:o.from, initial:o.from[0], tint:o.from==='Ja'?'@ink2':TINT[c.acc], fg:o.from==='Ja'?'@avfg':'#fff', time:o.time, to:o.from==='Ja'?'do: '+c.from.replace('Do: ',''):'do mnie', body:o.body, preview:o.body[0], open, one:!open,
      main:open && !!o.main, news:open && !!o.main && c.id===12, plain:!(!!o.main && c.id===12), attach:open && !!o.main && c.id===4, imgs:open && !!o.main,
      toggle:() => this.setState({open:{...s.open,[i]:!open}})}; }).filter(x => x.show || x.gap);
    const d = s.compose || {from:'praca',to:'',cc:'',subj:'',body:''};
    const set = k => e => this.setState({compose:{...this.state.compose,[k]:e.target.value},saved:false});
    const single = s.single;
    return {
      setRoot:this.setRoot, setQRef:this.ref('q'), toRef:this.ref('to'), taRef:this.ref('ta'), sqRef:this.ref('sq'), pkRef:this.ref('pk'), addRef:this.ref('addmain'), key:this.key,
      grad:GRAD[s.acc], sidebar:s.sidebar, noSidebar:!s.sidebar,
      showList:!single || !s.showThread, showPane:!single || s.showThread, single, bare:single&&!s.sidebar, listW:single?'auto':'360px', listFlex:single?'1':'none',
      splits:SPLITS.map(box), folders:FOLDERS.map(box),
      accs:ACCS.map(a => ({name:a[1],tint:DOT[a[0]],warn:s.problem==='auth'&&a[0]==='praca',...item(a[0]===s.acc),go:() => this.go(s.box,a[0])})),
      title:s.search!==null?'Szukaj':s.box, searching:s.search!==null, notSearching:s.search===null, sq:s.search||'', setSq:e => this.setState({search:e.target.value,sel:null}), closeSearch:() => { this.setState({search:null,sel:null}); this.focusBack(); },
      found:s.search? l.length+' we wszystkich kontach' : 'Wpisz nazwisko, temat albo słowo z treści', noResults:s.search!==null && !!s.search.trim() && !l.length,
      rows:l.map(m => { const on = c && m.id===c.id, mk = s.marked.includes(m.id); const th = THREADS[m.id]||[], who = th.length ? [...new Set(th.map(o => o[0]).concat(m.from))].map(x => x==='Ja'?x:x.split(' ')[0]).join(', ') : m.from; return {id:m.id,from:who,n:th.length?String(th.length+1):'',many:th.length>0,subj:m.subj,snip:m.body[0],time:s.until[m.id]&&this.where(m)==='Odłożone'?s.until[m.id]:m.time,initial:m.from.replace('Do: ','')[0].toUpperCase(),tint:mk?'@main':TINT[m.acc],tfg:mk?'@maini':'#fff',mk,notMk:!mk,dot:unread(m)?'@ink':'transparent',w:unread(m)?700:500,sw:unread(m)?700:400,bg:on||mk?'@f1':'transparent',cur:on?'true':'false',open:() => this.pick(m.id)}; }),
      count:l.length,
      has:!!c && !marked.length, many:marked.length>0, marked:marked.length, emptyBox:!l.length && s.search===null, noSel:!l.length && s.search!==null,
      emptyTitle:'Nic nie czeka w: '+s.box, canNext:SPLITS.includes(s.box),
      nextBox:() => this.go(SPLITS.find(x => x!==s.box && this.count(x)) || SPLITS[0]),
      m:c||{from:'',subj:'',acc:'',time:'',body:[],sum:'',to:''}, initial:c?c.from.replace('Do: ','')[0].toUpperCase():'', tint:c?TINT[c.acc]:'@ink2',
      msgs, meta:c?(n>1?n+' '+(n%10>=2&&n%10<=4&&(n%100<10||n%100>20)?'wiadomości':'wiadomości')+' · ':'')+[...new Set(items.map(o => o.from))].join(', ')+' · konto '+c.acc:'', ai:s.ai && !!c && !!c.sum, toggleAll:() => this.expandAll(),
      reply:s.reply && !!c, noReply:!s.reply && !!c && !this.editable(c), editable:this.editable(c), fixed:!this.editable(c), edit:() => this.edit(), text:s.text, setText:e => this.setState({text:e.target.value}), showImgs:s.imgs, hideImgs:!s.imgs, images:() => { this.setState({imgs:true}); this.focusBack(); },
      back:() => { this.setState({showThread:false}); this.focusBack(); }, toggleSide:() => this.setState({sidebar:!s.sidebar}),
      archive:() => this.archive(), snooze:() => this.openPicker('snooze'), markRead:() => this.markRead(), clear:() => { this.setState({marked:[]}); this.focusBack(); },
      startReply:() => this.openReply(), aiReply:() => { this.setState({text:c&&c.draft}); this.focusBack(); }, cancelReply:() => { this.setState({reply:false}); this.focusBack(); }, send:() => this.send(), sendLater:() => this.openPicker('later'),
      compose:!!s.compose, from:ACCS.slice(1).map(a => ({name:a[1],tint:DOT[a[0]],...item(d.from===a[0]),go:() => this.setState({compose:{...this.state.compose,from:a[0]}})})),
      to:d.to, cc:d.cc, subj:d.subj, body:d.body, setTo:set('to'), setCc:set('cc'), setSubj:set('subj'), setBody:set('body'), needTo:s.saved && !this.canSend(), files:d.files||[], openCompose:() => this.openCompose(), closeCompose:() => this.closeCompose(), attachFile:() => this.setState({compose:{...d,files:[{name:'umowa-v3.pdf',size:'180 KB'}]}}),
      picker:!!s.picker, pickerTitle:s.picker&&s.picker.kind==='later'?'Wyślij później':'Odłóż do', pickerTop:s.picker&&s.picker.kind==='later'?'auto':marked.length?'440px':'56px', pickerBottom:s.picker&&s.picker.kind==='later'?'96px':'auto', pickerLeft:s.picker&&s.picker.kind==='later'?'50%':single?'16px':marked.length?'50%':s.sidebar?'726px':'506px', tail:!!s.picker&&s.picker.kind==='snooze'&&!single&&!marked.length,
      times:s.picker?TIMES[s.picker.kind].map((t,i) => ({label:t[0],when:t[1],key:String(i+1),bg:i===s.picker.i?'@f1':'transparent',run:() => { this.choose(i); this.focusBack(); }})):[],
      noWorker:!!s.picker && !WORKER[(s.compose||c||{}).from && s.compose ? s.compose.from : (c||{}).acc], workerAcc:s.compose?s.compose.from:(c?c.acc:''),
      closePicker:() => { this.setState({picker:null}); this.focusBack(); },
      cmd:s.cmd, q:s.q, setQ:e => this.setState({q:e.target.value,cmdi:0}), openCmd:() => this.setState({cmd:true,q:'',cmdi:0}), closeCmd:() => { this.setState({cmd:false}); this.focusBack(); }, openSearch:() => this.openSearch(),
      commands:s.cmd?this.commands().map((x,i) => ({label:x[0],key:x[1],hasKey:!!x[1],sel:i===s.cmdi?'true':'false',bg:i===s.cmdi?'@f1':'transparent',run:() => { this.setState({cmd:false,q:''}); x[2](); this.focusBack(); }})):[], noCmd:s.cmd && !this.commands().length,
      toast:s.toast, undo:() => this.undo(),
      auth:s.problem==='auth', offline:s.problem==='offline', dismiss:() => { this.setState({problem:null}); this.focusBack(); }, relogin:() => this.setState({add:'warn',problem:null}),
      add:!!s.add, addStart:s.add==='start', addWarn:s.add==='warn', addSync:s.add==='sync', worker:s.worker?'true':'false', workerMark:s.worker?'✓':'', toggleWorker:() => this.setState({worker:!s.worker}),
      startAdd:() => this.setState({add:'start'}), toWarn:() => this.setState({add:'warn'}), toSync:() => this.setState({add:'sync'}), closeAdd:() => { this.setState({add:null}); this.focusBack(); }
    };
  }
}
'''
exec("def svg"+src.split("def svg")[1].split("ROW='''")[0])
NEW=svg('M11 2.5l2.5 2.5L6 12.5 3 13l.5-3zM9.5 4l2.5 2.5'); CLIP=svg('M11.5 7.5L7 12a2.6 2.6 0 0 1-3.7-3.7l5-5a1.8 1.8 0 0 1 2.5 2.5L6 10.6',14); SIDE=svg('M2.5 3.5h11v9h-11zM6.3 3.5v9'); CHECK=svg('M3.5 8.5l3 3 6-7',14)
def IF(k,body,hint='true'): return f'<sc-if value="{{{{ {k} }}}}" hint-placeholder-val="{{{{ {hint} }}}}">{body}</sc-if>'
def FOR(lst,var,body,n=3): return f'<sc-for list="{{{{ {lst} }}}}" as="{var}" hint-placeholder-count="{n}">{body}</sc-for>'
def side(lst,label,dot=False):
    d='<i aria-hidden="true" style="width:8px;height:8px;border-radius:50%;background:{{ s.tint }};flex:none;margin:0 4px"></i>' if dot else ''
    tail='<sc-if value="{{ s.warn }}" hint-placeholder-val="{{ false }}"><span style="font-size:12px;font-weight:600">zaloguj</span></sc-if>' if dot else '<span style="color:@ink2;font-weight:500">{{ s.count }}</span>'
    return f'<nav aria-label="{label}" style="display:flex;flex-direction:column;gap:2px">'+FOR(lst,'s',f'<button onClick="{{{{ s.go }}}}" aria-pressed="{{{{ s.on }}}}" style="display:flex;align-items:center;gap:10px;width:100%;height:34px;flex:none;border:0;border-radius:10px;padding:0 10px;background:{{{{ s.bg }}}};box-shadow:{{{{ s.shadow }}}};color:@ink;font-size:13px;font-weight:{{{{ s.w }}}};text-align:left">{d}<span style="flex:1;white-space:nowrap">{{{{ s.name }}}}</span>{tail}</button>')+'</nav>'
def head(t): return f'<p style="margin:2px 0 -6px;padding:0 10px;font-size:12px;font-weight:600;color:@ink2">{t}</p>'
def icon(h,label,ic): return f'<button onClick="{{{{ {h} }}}}" aria-label="{label}" style="width:28px;height:28px;flex:none;border:0;border-radius:8px;background:transparent;color:@ink2;display:flex;align-items:center;justify-content:center">{ic}</button>'
ASIDE=IF('sidebar','<aside style="width:220px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;gap:12px;padding:6px 10px 0;min-height:0;overflow-y:auto">'+'<div style="display:flex;align-items:center;justify-content:space-between">'+LIGHTS+icon('toggleSide','Ukryj pasek boczny',SIDE)+'</div>'
 +btn('openCompose','Nowa wiadomość','C',icon=NEW,extra='height:34px;border-radius:11px;justify-content:flex-start;')+btn('openCmd','Szukaj','⌘K',kind='quiet',icon=SEARCH,extra='height:32px;justify-content:flex-start;margin-top:-6px;')+head('Skrzynki')+side('splits','Skrzynki')+side('folders','Foldery')+head('Konta')+side('accs','Konta',True)+'</aside>')
LISTHEAD=('<div style="display:flex;align-items:center;gap:6px;height:56px;flex:none;padding:0 12px;border-bottom:1px solid @line">'
 +IF('noSidebar',LIGHTS+icon('toggleSide','Pokaż pasek boczny',SIDE),'false')
 +IF('notSearching','<h2 style="margin:0;padding:0 8px;font-size:15px;font-weight:600;flex:1;white-space:nowrap">{{ title }}</h2>'+icon('openSearch','Szukaj w poczcie',SEARCH)+icon('openCompose','Nowa wiadomość',NEW))
 +IF('searching','<label for="sq" style="position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)">Szukaj</label><input id="sq" ref="{{ sqRef }}" value="{{ sq }}" onChange="{{ setSq }}" placeholder="Szukaj w poczcie" autocomplete="off" style="flex:1;min-width:0;height:32px;box-sizing:border-box;border:0;border-radius:10px;background:@f0;color:@ink;font-size:13px;padding:0 12px">'+btn('closeSearch','Anuluj',kind='quiet'),'false')
 +'</div>')
ROW=FOR('rows','r','<button onClick="{{ r.open }}" aria-current="{{ r.cur }}" data-sel="{{ r.cur }}" style="display:flex;align-items:flex-start;gap:12px;width:100%;flex:none;border:0;border-radius:14px;padding:12px 12px 12px 8px;text-align:left;background:{{ r.bg }};color:@ink"><i aria-hidden="true" style="width:6px;height:6px;margin-top:13px;border-radius:50%;flex:none;background:{{ r.dot }}"></i><span aria-hidden="true" style="width:32px;height:32px;border-radius:10px;flex:none;display:flex;align-items:center;justify-content:center;background:{{ r.tint }};color:{{ r.tfg }};font-size:13px;font-weight:600">'+IF('r.notMk','{{ r.initial }}')+IF('r.mk',CHECK,'false')+'</span><span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:4px"><span style="display:flex;gap:8px;align-items:baseline"><span style="min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:13px;font-weight:{{ r.w }}">{{ r.from }}</span>'+IF('r.many','<span style="flex:none;font-size:11px;font-weight:600;color:@ink2;background:@f1;border-radius:6px;padding:0 6px;line-height:16px">{{ r.n }}</span>')+'<span style="flex:1"></span><span style="font-size:12px;color:@ink2;flex:none">{{ r.time }}</span></span><span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:13px;font-weight:{{ r.sw }}">{{ r.subj }}</span><span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:12px;color:@ink2">{{ r.snip }}</span></span></button>',8)
LIST=IF('showList','<section aria-label="Wiadomości" style="width:{{ listW }};flex:{{ listFlex }};min-width:0;display:flex;flex-direction:column;border-right:1px solid @line">'+LISTHEAD
 +IF('searching','<p style="margin:0;padding:10px 18px 2px;font-size:12px;color:@ink2">{{ found }}</p>','false')
 +'<div style="flex:1;min-height:0;overflow-y:auto;padding:10px;display:flex;flex-direction:column;gap:4px">'+ROW+IF('noResults','<p style="margin:0;padding:10px;font-size:13px">Brak wyników. Spróbuj innego słowa.</p>','false')+'</div></section>')
BODY=''
NEWS=IF('g.news','<div style="background:#ffffff;color:#1b1c1a;border-radius:12px;box-shadow:0 0 0 1px @line;overflow:hidden;flex:none"><div style="background:#2F3B33;color:#fff;padding:18px 24px;font-size:20px;font-weight:700">Tygodnik Kolejowy</div><div style="padding:20px 24px;display:flex;flex-direction:column;gap:14px;font-size:14px;line-height:1.55">'+IF('hideImgs','<div style="height:120px;border-radius:8px;background:#ececE6;display:flex;align-items:center;justify-content:center;font-size:12px;color:#55584f">Zablokowany obrazek</div>')+IF('showImgs','<div style="height:120px;border-radius:8px;background:linear-gradient(#20344A,#6E7F86 60%,#C9A77A)"></div>','false')+'<strong style="font-size:17px">Nocne pociągi wracają na dłużej</strong><p style="margin:0">{{ m.body.0 }}</p><span style="text-decoration:underline">Czytaj cały numer</span></div></div>','false')
ATT=IF('g.attach','<div style="display:flex;align-items:center;gap:10px;align-self:flex-start;height:44px;box-sizing:border-box;border-radius:12px;background:@f0;padding:0 8px 0 12px;font-size:13px">'+CLIP+'<span>harmonogram-q1.pdf</span><span style="font-size:12px;color:@ink2">240 KB</span><button style="height:28px;border:0;border-radius:8px;background:@f1;color:@ink;font-size:13px;font-weight:600;padding:0 12px">Otwórz</button></div>','false')
IMGS=IF('hideImgs','<div style="display:flex;align-items:center;gap:8px;font-size:12px;color:@ink2"><span>Zdalne obrazki są zablokowane.</span>'+btn('images','Pokaż tutaj',kind='quiet')+'</div>')
SUM=IF('ai','<p style="margin:0;background:@f0;border-radius:12px;padding:12px 14px;font-size:13px;line-height:1.5"><strong style="font-weight:600">W skrócie (AI).</strong> {{ m.sum }}</p>','false')
MAV='<span aria-hidden="true" style="width:32px;height:32px;border-radius:10px;flex:none;display:flex;align-items:center;justify-content:center;background:{{ g.tint }};color:{{ g.fg }};font-weight:600">{{ g.initial }}</span>'
MSGS=FOR('msgs','g',IF('g.gap','<div style="display:flex;justify-content:center;padding:8px 0;border-top:1px solid @line"><button onClick="{{ g.expand }}" style="height:28px;border:0;border-radius:8px;padding:0 12px;background:@f1;color:@ink;font-size:12px;font-weight:600">{{ g.gapText }}</button></div>','false')
  +IF('g.show','<section style="border-top:1px solid @line;display:flex;flex-direction:column">'
  +'<button onClick="{{ g.toggle }}" aria-expanded="{{ g.open }}" style="display:flex;align-items:center;gap:12px;width:100%;border:0;background:transparent;color:@ink;padding:14px 0;text-align:left">'+MAV
  +'<span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:3px"><strong style="font-size:13px;font-weight:600">{{ g.from }}</strong>'+IF('g.one','<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:13px;color:@ink2">{{ g.preview }}</span>','false')+IF('g.open','<span style="font-size:12px;color:@ink2">{{ g.to }}</span>')+'</span><span style="font-size:12px;color:@ink2;flex:none;align-self:flex-start;padding-top:2px">{{ g.time }}</span></button>'
  +IF('g.open','<div style="display:flex;flex-direction:column;gap:14px;padding:0 0 22px 44px;font-size:15px;line-height:1.65">'+IF('g.plain',FOR('g.body','p','<p style="margin:0;text-wrap:pretty">{{ p }}</p>'))+NEWS+ATT+IF('g.imgs',IMGS,'false')+'</div>')
  +'</section>'),4)
RBOX=IF('reply','<div style="background:@f0;border-radius:16px;padding:14px 16px 12px;display:flex;flex-direction:column;gap:10px;flex:none"><label for="ta" style="font-size:12px;color:@ink2">Do: {{ m.from }}, z konta {{ m.acc }}</label><textarea id="ta" ref="{{ taRef }}" value="{{ text }}" onChange="{{ setText }}" rows="4" placeholder="Napisz odpowiedź" style="border:0;outline:0;resize:none;background:transparent;color:@ink;font-size:14px;line-height:1.55;padding:0"></textarea><div style="display:flex;flex-wrap:wrap;gap:8px;align-items:center">'+IF('ai',btn('aiReply','Szkic AI',kind='quiet'),'false')+btn('sendLater','Wyślij później','⌘⇧↩',kind='quiet')+'<span style="flex:1"></span>'+btn('cancelReply','Anuluj','Esc')+btn('send','Wyślij','⌘↩',kind='main')+'</div></div>','false')
EMPTY=('<div style="position:relative;flex:1;min-width:0;overflow:hidden;display:flex;flex-direction:column;justify-content:flex-end;align-items:flex-start;gap:8px;padding:40px;background:{{ grad }}"><svg aria-hidden="true" viewBox="-3 -3 106 106" width="480" height="480" fill="none" stroke="currentColor" stroke-width="6.4" style="position:absolute;right:-100px;top:-110px;opacity:.14"><path d="M7 28V23A16 16 0 0 1 23 7H28M72 7H77A16 16 0 0 1 93 23V28M93 72V77A16 16 0 0 1 77 93H72M28 93H23A16 16 0 0 1 7 77V72M36 7H64M93 36V64M64 93H36M7 64V36"/></svg>'
 +IF('noSidebar','<div style="position:absolute;left:10px;top:10px;display:flex;align-items:center;gap:8px">'+LIGHTS+icon('toggleSide','Pokaż pasek boczny',SIDE)+'</div>','false')
 +'<h2 style="margin:0;font-size:24px;font-weight:600;letter-spacing:-.015em">{{ emptyTitle }}</h2><p style="margin:0 0 8px;font-size:13px">Nowe wiadomości pojawią się tutaj.</p>'+IF('canNext',btn('nextBox','Następna skrzynka',kind='main'))+'</div>')
PANE=IF('showPane','<article style="flex:1;min-width:0;display:flex;flex-direction:column">'
 +IF('has','<div style="display:flex;align-items:center;gap:6px;height:56px;flex:none;padding:0 16px;border-bottom:1px solid @line">'+IF('bare',LIGHTS,'false')+IF('single',btn('back','Lista','Esc',kind='quiet',icon=BACK),'false')+btn('archive','Archiwizuj','E',icon=ARCH)+IF('fixed',btn('snooze','Odłóż','H',icon=CLOCK))+'<span style="flex:1"></span>'+IF('editable',btn('edit','Edytuj','↩',kind='main',icon=NEW),'false')+IF('noReply',btn('startReply','Odpowiedz','R',kind='main',icon=REPLY))+'</div><div style="flex:1;min-height:0;overflow-y:auto;padding:32px 40px 80px"><div style="max-width:680px;margin:0 auto;display:flex;flex-direction:column;gap:20px"><div style="display:flex;flex-direction:column;gap:8px"><h1 style="margin:0;font-size:20px;font-weight:600;line-height:1.25;letter-spacing:-.015em;text-wrap:balance">{{ m.subj }}</h1><span style="font-size:12px;color:@ink2">{{ meta }}</span></div>'+SUM+'<div style="display:flex;flex-direction:column">'+MSGS+'</div>'+RBOX+IF('noReply','<button onClick="{{ startReply }}" style="display:flex;align-items:center;gap:10px;width:100%;height:48px;flex:none;border:0;border-radius:14px;background:@f0;color:@ink2;padding:0 10px 0 16px;text-align:left;font-size:13px"><span style="flex:1">Odpowiedz: {{ m.from }}</span>'+cap('R')+'</button>')+'</div></div>')
 +IF('many','<div style="flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;padding:24px"><p style="margin:0;font-size:24px;font-weight:600">Zaznaczone: {{ marked }}</p><div style="display:flex;flex-wrap:wrap;justify-content:center;gap:8px">'+btn('clear','Anuluj','Esc')+btn('markRead','Przeczytane')+btn('snooze','Odłóż','H',icon=CLOCK)+btn('archive','Archiwizuj','E',kind='main',icon=ARCH)+'</div></div>','false')
 +'</article>')
def field(i,label,val,setter,ref=''):
    return f'<div style="display:flex;align-items:center;gap:10px;height:36px;flex:none;border-bottom:1px solid @line"><label for="{i}" style="width:48px;flex:none;font-size:12px;color:@ink2">{label}</label><input id="{i}" {ref} value="{{{{ {val} }}}}" onChange="{{{{ {setter} }}}}" autocomplete="off" style="flex:1;min-width:0;border:0;outline:0;background:transparent;color:@ink;font-size:13px;padding:0"></div>'
COMPOSE=IF('compose','<div style="position:absolute;inset:0;z-index:3;display:flex;align-items:center;justify-content:center;padding:16px;background:@scrim"><div role="dialog" aria-label="Nowa wiadomość" style="width:640px;max-width:100%;max-height:100%;overflow-y:auto;box-sizing:border-box;background:@panel;border-radius:16px;box-shadow:@shadow;padding:16px 20px;display:flex;flex-direction:column;gap:6px"><h2 style="margin:0 0 4px;font-size:15px;font-weight:600">Nowa wiadomość</h2><div style="display:flex;align-items:center;gap:10px;height:36px;border-bottom:1px solid @line"><span style="width:48px;font-size:12px;color:@ink2">Od</span>'+seg('from','Konto nadawcy',dot=True)+'</div>'
 +field('to','Do','to','setTo','ref="{{ toRef }}"')+field('cc','DW','cc','setCc')+field('su','Temat','subj','setSubj')
 +'<label for="bd" style="position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)">Treść</label><textarea id="bd" value="{{ body }}" onChange="{{ setBody }}" rows="9" style="flex:none;border:0;outline:0;resize:none;background:transparent;color:@ink;font-size:14px;line-height:1.55;padding:8px 0"></textarea>'
 +FOR('files','f','<div style="display:flex;align-items:center;gap:8px;align-self:flex-start;height:28px;border-radius:8px;background:@f1;padding:0 10px;font-size:12px">'+CLIP+'<span>{{ f.name }}</span><span style="color:@ink2">{{ f.size }}</span></div>',1)
 +IF('needTo','<p role="alert" style="margin:0;font-size:12px;font-weight:600">Dodaj adresata i temat albo treść.</p>','false')
 +'<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;padding-top:8px">'+btn('attachFile','Załącz',kind='quiet',icon=CLIP,extra='margin-left:-12px;')+btn('sendLater','Wyślij później','⌘⇧↩',kind='quiet')+'<span style="flex:1"></span>'+btn('closeCompose','Anuluj','Esc')+btn('send','Wyślij','⌘↩',kind='main')+'</div></div></div>','false')
PICK=IF('picker','<div style="position:absolute;inset:0;z-index:6"><div role="dialog" aria-label="{{ pickerTitle }}" style="position:absolute;top:{{ pickerTop }};bottom:{{ pickerBottom }};left:{{ pickerLeft }};width:272px;background:@panel;border-radius:16px;box-shadow:@shadow;padding:6px">'+IF('tail','<i aria-hidden="true" style="position:absolute;top:-5px;left:64px;width:12px;height:12px;background:@panel;transform:rotate(45deg);border-radius:2px"></i>')+'<div ref="{{ pkRef }}" tabindex="-1" style="outline:0;position:relative;padding:8px 10px 6px;font-size:15px;font-weight:600">{{ pickerTitle }}</div>'
 +FOR('times','t','<button onClick="{{ t.run }}" style="position:relative;display:flex;align-items:center;gap:10px;width:100%;height:32px;border:0;border-radius:10px;padding:0 10px;text-align:left;background:{{ t.bg }};color:@ink;font-size:13px"><span style="flex:1">{{ t.label }}</span><span style="font-size:12px;color:@ink2">{{ t.when }}</span>'+cap('{{ t.key }}')+'</button>',4)
 +IF('noWorker','<p style="margin:6px 0 0;padding:8px 10px;border-top:1px solid @line;font-size:12px;line-height:1.4;color:@ink2">Konto {{ workerAcc }} nie ma workera. Zadziała tylko przy włączonej aplikacji.</p>','false')
 +'<div style="display:flex;justify-content:flex-end;padding:6px 4px 2px">'+btn('closePicker','Anuluj','Esc',kind='quiet')+'</div></div></div>','false')
def msgcard(k,title,text,buttons):
    return IF(k,f'<div role="alert" style="position:absolute;left:12px;bottom:12px;z-index:2;width:320px;box-sizing:border-box;border-radius:16px;background:@panel;box-shadow:@shadow;padding:16px;display:flex;flex-direction:column;gap:8px"><strong style="font-size:15px;font-weight:600">{title}</strong><span style="font-size:13px;line-height:1.45">{text}</span><div style="display:flex;justify-content:flex-end;gap:8px;padding-top:4px">{buttons}</div></div>','false')
MSG=msgcard('auth','Konto praca wymaga logowania','Google odrzucił token. Pozostałe konta działają, a akcje z tego konta czekają w kolejce.',btn('dismiss','Później')+btn('relogin','Zaloguj'))+msgcard('offline','Brak sieci','3 akcje czekają w kolejce i wyjdą po połączeniu. Czytanie i szukanie działa lokalnie.',btn('dismiss','OK'))
def bar(label,val,pct): return f'<div style="display:flex;flex-direction:column;gap:6px"><div style="display:flex;justify-content:space-between;font-size:13px"><span>{label}</span><span style="color:@ink2">{val}</span></div><div style="height:6px;border-radius:3px;background:@f1"><div style="height:6px;border-radius:3px;width:{pct}%;background:@ink"></div></div></div>'
def step(k,title,inner,buttons): return IF(k,f'<h2 style="margin:0;font-size:24px;font-weight:600;letter-spacing:-.015em">{title}</h2>{inner}<div style="display:flex;justify-content:flex-end;gap:8px;padding-top:8px">{buttons}</div>','false')
P='<p style="margin:0;font-size:13px;line-height:1.55">'
ADD=IF('add','<div style="position:absolute;inset:0;z-index:4;display:flex;align-items:center;justify-content:center;padding:16px;background:{{ grad }}"><div style="position:absolute;left:20px;top:18px">'+LIGHTS+'</div><div role="dialog" aria-label="Dodawanie konta" style="width:460px;max-width:100%;box-sizing:border-box;background:@panel;border-radius:16px;box-shadow:@shadow;padding:20px;display:flex;flex-direction:column;gap:12px">'
 +step('addStart','Dodaj konto Gmail',P+'Poczta zostaje na tym Macu. Logowanie otwiera się w przeglądarce, a token trafia do pęku kluczy.</p>',btn('closeAdd','Anuluj')+btn('toWarn','Zaloguj przez Google',kind='main'))
 +step('addWarn','Google pokaże ostrzeżenie',P+'To nasza prywatna aplikacja bez weryfikacji Google. Wybierz „Zaawansowane”, potem przejdź do aplikacji.</p><button onClick="{{ toggleWorker }}" role="checkbox" aria-checked="{{ worker }}" style="display:flex;gap:10px;align-items:flex-start;border:0;border-radius:12px;background:@f0;color:@ink;padding:12px;text-align:left;font-size:13px;line-height:1.45"><span aria-hidden="true" style="width:18px;height:18px;flex:none;border-radius:6px;box-shadow:inset 0 0 0 1px @ink2;display:flex;align-items:center;justify-content:center">{{ workerMark }}</span><span><strong style="font-weight:600">Włącz worker dla tego konta.</strong> Odłożone i zaplanowane działają przy wyłączonym Macu. Serwer przechowuje wtedy token z dostępem do całej skrzynki.</span></button>',btn('closeAdd','Anuluj')+btn('toSync','Otwórz Google',kind='main'))
 +step('addSync','Pobieram pocztę',bar('Nagłówki całej skrzynki','18 240 z 42 000',43)+bar('Treść z ostatnich 90 dni','1 120 z 3 400',33)+P+'Możesz już pracować. Reszta dociąga się w tle.</p>',btn('closeAdd','Przejdź do poczty',kind='main'))
 +'</div></div>','false')
exec("TOAST='''"+src.split("TOAST='''")[1].split("ROOT=")[0])
exec(src[src.index("CMD='''"):src.index("TOAST='''")])
ROOT='<div ref="{{ setRoot }}" tabindex="0" onKeyDown="{{ key }}" aria-label="Poczta" style="outline:0;position:relative;width:@vw;height:@vh;box-sizing:border-box;overflow:hidden;display:flex;gap:0;padding:10px;background:{{ grad }};color:@ink;font-family:-apple-system,BlinkMacSystemFont,Inter,sans-serif;font-size:13px;">'
CARD='<main style="position:relative;flex:1;min-width:0;min-height:0;display:flex;background:@page;border-radius:10px;overflow:hidden;box-shadow:0 0 0 1px @line,@sh1">'
B=ROOT+ASIDE+CARD+IF('emptyBox',IF('noSidebar','','false')+EMPTY,'false')+LIST.replace('<section ','<section data-x="list" ',1)+PANE+MSG+TOAST+'</main>'+COMPOSE+ADD+PICK+CMD.replace('left:@cmdl','left:0')+'</div>'
# empty box replaces list and pane
B=B.replace('<sc-if value="{{ showList }}"','<sc-if value="{{ showList }}"',1)
LOGIC=LOGIC.replace("showList:!single || !s.showThread, showPane:!single || s.showThread","showList:(!single || !s.showThread) && !(!l.length && s.search===null), showPane:(!single || s.showThread) && !(!l.length && s.search===null)")
base=src[src.index('L=dict('):src.index("T={'A'")]
exec(base)
L.update(dp='#75602C',dq='#8C4A74',dr='#456B50'); D.update(dp='#D9BC6A',dq='#E59AC8',dr='#94C7A2'); L['scrim']='rgba(20,18,16,.24)'; D['scrim']='rgba(0,0,0,.45)'
STATES=[('main','Główne okno: klikalny prototyp',{}),
('thread','Długi wątek: zwinięte starsze',{'sel':4}),
('threadopen','Wątek rozwinięty (O)',{'sel':1,'all':True,'older':True}),
('news','Newsletter HTML',{'box':'Newslettery','sel':12}),
('compose','Nowa wiadomość (C)',{'compose':{'from':'praca','to':'marta@example.com','cc':'','subj':'Umowa, wersja 3','body':'Cześć Marta,\n\nw załączniku wersja z 60 dniami wypowiedzenia.','files':[{'name':'umowa-v3.pdf','size':'180 KB'}]}}),
('snooze','Odłóż (H), konto bez workera',{'sel':3,'picker':{'kind':'snooze','i':1}}),
('search','Szukanie we wszystkich kontach (/)',{'search':'klucz','sel':3}),
('multi','Zaznaczanie wielu (X)',{'marked':[2,3,5],'sel':3}),
('add','Dodawanie konta: ostrzeżenie i worker',{'add':'warn'}),
('sync','Pierwsza synchronizacja',{'add':'sync'}),
('auth','Jedno konto wymaga logowania',{'problem':'auth'}),
('offline','Brak sieci, kolejka akcji',{'problem':'offline','toast':{'msg':'Zarchiwizowano','undo':{},'ms':6000}}),
('empty','Pusta skrzynka',{'box':'Newslettery','loc':{'12':'Archiwum','13':'Archiwum'}}),
('small','Małe okno 760×520',{'sidebar':False,'single':True}),
('ai','Później, etap 6: streszczenie i szkic AI',{'ai':True,'reply':True,'text':'Cześć Marta, 60 dni jest dla mnie w porządku, kary też.'})]
boards={};order=[];notes={}
for i,(name,title,seed) in enumerate(STATES):
    w,h=(760,520) if name=='small' else (1280,800)
    for t in (0,1):
        v=dict(D if t else L); v['avfg']='#161718' if t else '#fff'; v.update(vw=f'{w}px',vh=f'{h}px',cmdl='0px')
        grad={k:f'linear-gradient(145deg,{c[2*t]},{c[2*t+1]})' for k,c in FAM.items()}
        s=(B+'\x00'+LOGIC).replace('@GRAD',json.dumps(grad)).replace('@SEED',json.dumps(seed,ensure_ascii=False))
        s=re.sub(r'(?<![A-Za-z0-9.])@([a-z]+[0-9]?)\b',lambda m:v[m[1]],s)
        html,js=s.split('\x00')
        fn=f'B{name}{"Dark" if t else ""}.dc.html'
        ttl=title+(', ciemny' if t else ', jasny')
        open('project/'+fn,'w').write(f'''<!doctype html>
<html lang="pl">
<head>
<meta charset="utf-8">
<title>{ttl}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400..700&amp;display=swap">
<style>
body{{margin:0}}
button,input,textarea{{font-family:inherit;line-height:1.2}}
button{{cursor:default}}
button:focus-visible{{outline:3px solid {v['ink2']};outline-offset:-1px}}
textarea::placeholder,input::placeholder{{color:{v['ink2']};opacity:1}}
</style>
</helmet>
{html}
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{w},"height":{h}}}}}'>
{js}</script>
</body>
</html>
''')
        boards[fn]=dict(x=(i%3)*2900+t*1360,y=(i//3)*1040,w=w,h=h,title=ttl,page='b',is_interactive=True); order.append(fn)
    notes[f'b{i}']=dict(x=(i%3)*2900,y=(i//3)*1040-200,text=f'{i+1}. {title}',kind='title1',maxW=2640,page='b')
old=json.load(open('canvas.live.json'))
for k,b in old['boards'].items(): b['page']='kierunki'
for k,n in old['notes'].items(): n['page']='kierunki'
old['boards'].update(boards); old['notes'].update(notes); old['order']+=order
old['pages']=[{'id':'b','name':'B rozwinięte'},{'id':'kierunki','name':'Kierunki A, B, C'}]
old['launch']={'view':'canvas','page':'b'}; old['title']='Klient poczty'
json.dump(old,open('project/canvas.json','w'),ensure_ascii=False,indent=1)
