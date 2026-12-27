import json,re,datetime
LOGIC = r'''
const M = (id,from,acc,split,time,unread,subj,older,sum,draft,body) => ({id,from,acc,split,time,unread,subj,older,sum,draft,body});
const MAILS = [
 M(1,'Marta Zielińska','praca','Ludzie','9:42',true,'Umowa z Norwidem: dwie poprawki przed podpisem',2,'Norwid chce 30 dni wypowiedzenia i niższych kar. Marta proponuje 60 dni i zgodę na kary. Czeka na odpowiedź do środy.','Cześć Marta, 60 dni jest dla mnie w porządku, kary też. Możesz odesłać im umowę w tej wersji.',['Cześć, prawnicy Norwida odesłali umowę. Zostały dwie rzeczy: termin wypowiedzenia chcą skrócić z 90 do 30 dni, a kary umowne ograniczyć do wartości jednego miesiąca.','Na 30 dni bym się nie zgodziła, 60 to rozsądny środek. Kary są w porządku.','Dasz znać do środy? W czwartek rano mamy podpis.']),
 M(2,'Tomek Wrona','prywatne','Ludzie','8:15',true,'Narty w lutym, kto się pisze?',4,'Dom na 8 osób, 12–19 lutego. Pięć osób potwierdzonych, rezerwacja ważna do piątku.','Piszę się. Daj znać, ile przelać zaliczki i do kiedy.',['Znalazłem dom na osiem osób, 12 do 19 lutego. Dziesięć minut pieszo do wyciągu.','Na razie jest nas pięcioro. Rezerwacja wisi do piątku, potem przepada, więc piszcie szybko.']),
 M(3,'Helena Brandt','projekt','Ludzie','7:58',true,'Webhook zwraca 401 po rotacji klucza',1,'Od 22:10 wszystkie webhooki zwracają 401. Helena pyta, czy nowy klucz wymaga aktywacji.','Cześć Helena, sprawdzam to teraz. Prześlij mi proszę identyfikator jednego z odrzuconych żądań, bez klucza.',['Po wczorajszej rotacji klucza każdy webhook kończy się kodem 401. Stary klucz działał do 22:10.','Podpis liczymy tak samo jak wcześniej. Czy nowy klucz ma inny format, czy trzeba go gdzieś jeszcze aktywować?']),
 M(4,'Piotr Sowa-Konstantynowicz','praca','Ludzie','wczoraj',false,'Re: Fwd: Re: Harmonogram wdrożenia na pierwszy kwartał, wersja po uwagach działu bezpieczeństwa',11,'Testy penetracyjne tydzień później, start bez zmian. Plan przyjęty w poniedziałek, jeśli nie będzie uwag.','Nie mam uwag, plan jest dla mnie w porządku.',['Poprawiłem harmonogram po uwagach bezpieczeństwa. Testy penetracyjne przesunęły się o tydzień, start produkcyjny zostaje bez zmian.','Jeśli nikt nie zgłosi uwag do poniedziałku, uznaję plan za przyjęty.']),
 M(5,'Ola Kurek','projekt','Ludzie','wczoraj',false,'Faktura za grudzień',0,'Faktura za grudzień, płatna w 14 dni, to samo konto.','Dzięki, przekazuję do opłacenia.',['Hej, w załączniku faktura za grudzień. Termin płatności to 14 dni, numer konta bez zmian.']),
 M(6,'Igor Maj','prywatne','Ludzie','pt.',false,'Klucze do piwnicy',0,'Klucze są u sąsiadki spod numeru 4. Igor wraca w niedzielę.','Dzięki, odbiorę jutro.',['Zostawiłem klucze u sąsiadki spod czwórki. Wracam w niedzielę wieczorem.']),
 M(7,'Joanna Lis','praca','Ludzie','pt.',false,'Plan urlopów na drugi kwartał',1,'Joanna prosi o wpisanie urlopów do końca tygodnia.','Wpiszę dziś po południu.',['Zbieram urlopy na drugi kwartał. Wpiszcie swoje terminy do arkusza do końca tygodnia.']),
 M(8,'Babcia Halina','prywatne','Ludzie','czw.',false,'Obiad w niedzielę',0,'Obiad w niedzielę o 14.','Będę, przyniosę ciasto.',['Czekam w niedzielę o czternastej. Zrobię rosół.']),
 M(9,'Monitoring','projekt','Powiadomienia','6:30',true,'Dysk na node-2 zajęty w 86%',0,'node-2 przekroczył próg 85% przez obrazy kontenerów.','Biorę to na siebie.',['Próg ostrzegawczy to 85%. Największy przyrost od wczoraj: katalog z obrazami kontenerów.']),
 M(10,'Rejestr domen','prywatne','Powiadomienia','wczoraj',false,'Domena wygasa za 30 dni',0,'Domena odnowi się sama, jeśli karta jest ważna.','Dziękuję.',['Automatyczne odnowienie jest włączone. Nie musisz nic robić, jeśli karta jest aktualna.']),
 M(11,'Kalendarz','praca','Powiadomienia','wczoraj',false,'Przypomnienie: przegląd kwartalny w czwartek',0,'Przegląd kwartalny w czwartek o 10.','Będę.',['Przegląd kwartalny zaczyna się w czwartek o 10:00.']),
 M(12,'Tygodnik Kolejowy','prywatne','Newslettery','sob.',true,'Nocne pociągi wracają na dłużej',0,'Numer o połączeniach nocnych i remoncie linii nadmorskiej.','Dziękuję.',['W tym numerze: nowe połączenia nocne, remont linii nadmorskiej i rozmowa z dyżurnym ruchu.']),
 M(13,'Przegląd API','praca','Newslettery','śr.',false,'Co nowego w specyfikacjach, grudzień',0,'Zmiany w specyfikacjach z ostatniego miesiąca.','Dziękuję.',['Krótki przegląd zmian w specyfikacjach i narzędziach z ostatniego miesiąca.'])
];
const SPLITS = ['Ludzie','Powiadomienia','Newslettery'];
const ACCS = [['all','Wszystkie'],['praca','praca'],['prywatne','prywatne'],['projekt','projekt']];
const TINT = {praca:'#8F7944',prywatne:'#A96A92',projekt:'#64896D'};
const GRAD = @GRAD;
const fold = s => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/ł/g,'l');
class Component extends DCLogic {
  state = Object.assign({acc:'all',split:'Ludzie',sel:1,open:false,gone:[],read:[],toast:null,cmd:false,q:'',cmdi:0,reply:false,text:'',imgs:false}, @SEED);
  rootEl = null; qEl = null; taEl = null;
  setRoot = el => { this.rootEl = el; };
  setQRef = el => { this.qEl = el; };
  setTaRef = el => { this.taEl = el; };
  wasCmd = @SEEDCMD; wasReply = @SEEDREPLY;
  componentDidUpdate() {
    const cmd = this.state.cmd, reply = this.state.reply;
    if (cmd && !this.wasCmd && this.qEl) this.qEl.focus();
    else if (reply && !cmd && !this.wasReply && this.taEl) this.taEl.focus();
    this.wasCmd = cmd; this.wasReply = reply;
    const sel = cmd && this.rootEl && this.rootEl.querySelector('[data-sel="true"]'); if (sel) sel.scrollIntoView({block:'nearest'});
  }
  refocus() { setTimeout(() => { const el = this.state.reply && this.taEl && this.taEl.isConnected ? this.taEl : this.rootEl; if (el) el.focus({preventScroll:true}); }, 0); }
  inAcc(m, acc) { return acc === 'all' || m.acc === acc; }
  list(s = this.state) { return MAILS.filter(m => m.split === s.split && this.inAcc(m, s.acc) && !s.gone.includes(m.id)); }
  cur() { const l = this.list(); return l.find(m => m.id === this.state.sel) || l[0] || null; }
  reset() { return {reply:false,text:'',imgs:false,cmd:false,q:''}; }
  go(split, acc = this.state.acc) { const f = MAILS.find(m => m.split === split && this.inAcc(m, acc) && !this.state.gone.includes(m.id)); this.setState({...this.reset(),split,acc,sel:f?f.id:null,open:false}); this.refocus(); }
  move(d) { const l = this.list(), c = this.cur(); if (!c) return; const n = l[Math.max(0,Math.min(l.length-1,l.indexOf(c)+d))]; this.setState({sel:n.id,reply:false,text:'',imgs:false}); }
  openMail(id) { this.setState(s => ({...this.reset(),sel:id,open:true,read:s.read.concat(id)})); this.refocus(); }
  done(msg, keepText) { const l = this.list(), c = this.cur(); if (!c) return; const i = l.indexOf(c), n = l[i+1] || l[i-1]; const text = keepText ? this.state.text : ''; this.setState(s => ({...this.reset(),gone:s.gone.concat(c.id),sel:n?n.id:null,open:n?s.open:false,toast:{msg,id:c.id,text}})); this.refocus(); }
  undo() { const t = this.state.toast; if (!t) return; const m = MAILS.find(x => x.id === t.id); this.setState(s => ({gone:s.gone.filter(x => x !== t.id),split:m.split,acc:s.acc === 'all' ? 'all' : m.acc,sel:t.id,toast:null,text:t.text||'',reply:!!t.text,open:t.text?true:s.open})); if (!t.text) this.refocus(); }
  startReply(text) { if (this.cur()) this.setState({open:true,reply:true,cmd:false,q:'',text:text||''}); this.refocus(); }
  send(later) { if (!this.state.text.trim()) return; this.done(later ? 'Wyjdzie jutro o 8:00' : 'Wysłano i zarchiwizowano', true); }
  commands() {
    const s = this.state;
    const all = [];
    if (s.reply) all.push(['Wyślij','⌘↩',() => this.send()], ['Wyślij później: jutro 8:00','⌘⇧↩',() => this.send(true)]);
    all.push(
      ['Archiwizuj','E',() => this.done('Zarchiwizowano')],
      ['Odłóż do jutra, 8:00','H',() => this.done('Wróci jutro o 8:00')],
      ['Odpowiedz','R',() => this.startReply()],
      ['Odpowiedz szkicem AI','⇧R',() => this.startReply((this.cur()||{}).draft)],
      ...SPLITS.map((n,i) => ['Przejdź do: '+n, String(i+1), () => this.go(n)]),
      ...ACCS.map(a => ['Konto: '+a[1], '', () => this.go(this.state.split, a[0])])
    );
    const q = fold(s.q.trim());
    const mails = q ? MAILS.filter(m => !s.gone.includes(m.id) && fold(m.from+' '+m.subj+' '+m.body.join(' ')).includes(q)).slice(0,4).map(m => [m.from+': '+m.subj,'',() => { this.setState({split:m.split,acc:'all'}); this.openMail(m.id); }]) : [];
    return all.filter(c => fold(c[0]).includes(q)).concat(mails);
  }
  key = e => {
    const typing = /INPUT|TEXTAREA/.test(e.target.tagName), k = e.key.toLowerCase(), mod = e.metaKey || e.ctrlKey;
    if (mod && k === 'k') { e.preventDefault(); this.setState(s => ({cmd:!s.cmd,q:'',cmdi:0})); if (this.state.cmd === false) this.refocus(); return; }
    if (this.state.cmd) {
      const n = this.commands().length;
      if (k === 'arrowdown' || k === 'arrowup') { e.preventDefault(); if (n) this.setState(s => ({cmdi:(s.cmdi+(k==='arrowdown'?1:n-1))%n})); return; }
      if (k === 'enter') { e.preventDefault(); const c = this.commands()[this.state.cmdi]; if (c) { this.setState({cmd:false,q:''}); c[2](); this.refocus(); } return; }
    }
    if (mod && k === 'enter' && this.state.reply) { e.preventDefault(); this.send(e.shiftKey); return; }
    if (k === 'escape') { if (this.state.cmd) this.setState({cmd:false,q:''}); else if (this.state.reply) this.setState({reply:false}); else this.setState({open:false}); this.refocus(); return; }
    if (typing || this.state.cmd || mod || e.altKey) return;
    if (k === 'enter' && e.target === this.rootEl && this.cur()) { e.preventDefault(); this.openMail(this.cur().id); return; }
    const act = {j:() => this.move(1),k:() => this.move(-1),arrowdown:() => this.move(1),arrowup:() => this.move(-1),e:() => this.done('Zarchiwizowano'),h:() => this.done('Wróci jutro o 8:00'),r:() => this.startReply(e.shiftKey ? (this.cur()||{}).draft : ''),z:() => this.undo(),'1':() => this.go(SPLITS[0]),'2':() => this.go(SPLITS[1]),'3':() => this.go(SPLITS[2])}[k];
    if (act) { e.preventDefault(); act(); }
  }
  renderVals() {
    const s = this.state, l = this.list(), c = this.cur();
    const unread = m => m.unread && !s.read.includes(m.id);
    const i = c ? l.indexOf(c) : -1, next = c ? l[i+1] : null;
    const count = (split, acc) => MAILS.filter(m => m.split===split && this.inAcc(m,acc) && !s.gone.includes(m.id)).length;
    const item = on => ({on:on?'true':'false',bg:on?'@cur':'transparent',w:on?600:500,shadow:on?'@sh1':'none'});
    return {
      setRoot:this.setRoot, setQRef:this.setQRef, setTaRef:this.setTaRef, key:this.key,
      grad:GRAD[s.acc], toast:s.toast, cmd:s.cmd, q:s.q, reply:s.reply && !!c, noReply:!s.reply && !!c, text:s.text, showImgs:s.imgs, hideImgs:!s.imgs,
      rows:l.map(m => ({...m,initial:m.from[0],tint:TINT[m.acc],dot:unread(m)?'@ink':'transparent',w:unread(m)?700:500,sw:unread(m)?700:400,bg:c&&m.id===c.id?'@f1':'transparent',cur:c&&m.id===c.id?'true':'false',snip:m.body[0],open:() => this.openMail(m.id)})),
      queue:l.map(m => ({...m,...item(c&&m.id===c.id),weight:unread(m)?700:500,open:() => this.openMail(m.id)})),
      splits:SPLITS.map((n,x) => ({name:n,count:count(n,s.acc),key:String(x+1),...item(n===s.split),go:() => this.go(n)})),
      accs:ACCS.map(a => ({name:a[1],tint:TINT[a[0]]||'@ink2',...item(a[0]===s.acc),go:() => this.go(s.split,a[0])})),
      m:c||{from:'',subj:'',body:[],sum:'',time:'',acc:''}, initial:c?c.from[0]:'', tint:c?TINT[c.acc]:'@ink2',
      has:!!c, empty:!c, listing:!s.open && !!c, reading:s.open && !!c, older:!!c && c.older>0, olderText:c?'Wcześniejsze wiadomości w wątku: '+c.older:'',
      left:l.length, pos:(i+1)+' z '+l.length, nextFrom:next?next.from:'Koniec kolejki', nextSubj:next?next.subj:'',
      emptyTitle:s.acc==='all'?'Nic nie czeka w: '+s.split:'Nic nie czeka na koncie '+s.acc,
      commands:s.cmd?this.commands().map((c,x) => ({label:c[0],key:c[1],hasKey:!!c[1],run:() => { this.setState({cmd:false,q:''}); c[2](); this.refocus(); },bg:x===s.cmdi?'@f1':'transparent',sel:x===s.cmdi?'true':'false'})):[],
      noCmd:s.cmd && this.commands().length===0,
      openCmd:() => this.setState({cmd:true,q:'',cmdi:0}), closeCmd:() => { this.setState({cmd:false,q:''}); this.refocus(); },
      setQ:e => this.setState({q:e.target.value,cmdi:0}), setText:e => this.setState({text:e.target.value}),
      back:() => { this.setState({open:false,reply:false}); this.refocus(); }, archive:() => this.done('Zarchiwizowano'), snooze:() => this.done('Wróci jutro o 8:00'),
      startReply:() => this.startReply(), aiReply:() => this.startReply(c&&c.draft), cancelReply:() => { this.setState({reply:false}); this.refocus(); },
      send:() => this.send(), sendLater:() => this.send(true), undo:() => this.undo(), images:() => { this.setState({imgs:true}); this.refocus(); },
      nextSplit:() => { const n = SPLITS.find(x => x!==s.split && count(x,s.acc)); this.go(n||SPLITS[0], n?s.acc:'all'); }
    };
  }
}
'''
def svg(d,s=16): return f'<svg aria-hidden="true" width="{s}" height="{s}" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" style="flex:none"><path d="{d}"/></svg>'
ARCH=svg('M2.5 3h11v3h-11zM3.5 6v7h9V6M6.5 8.7h3'); CLOCK=svg('M8 2.5a5.5 5.5 0 1 1 0 11 5.5 5.5 0 0 1 0-11zM8 5v3.3l2.2 1.3'); SEARCH=svg('M7 11.8a4.8 4.8 0 1 0 0-9.6 4.8 4.8 0 0 0 0 9.6zM10.5 10.5L14 14',14); REPLY=svg('M6 3.5L3 6.5l3 3M3.3 6.5h6a3.6 3.6 0 0 1 3.7 3.7v2'); BACK=svg('M10 3L5 8l5 5')
def cap(k,main=False):
    bg='@capm' if main else '@f1'
    return f'<kbd style="display:inline-flex;align-items:center;justify-content:center;height:20px;min-width:20px;box-sizing:border-box;padding:0 5px;border-radius:6px;background:{bg};font-family:inherit;font-size:11px;font-weight:500;flex:none">{k}</kbd>'
def btn(h,label,k='',kind='text',icon='',extra=''):
    bg,fg={'main':('@main','@maini'),'text':('@f1','@ink'),'quiet':('transparent','@ink2')}[kind]
    return f'<button onClick="{{{{ {h} }}}}" style="display:inline-flex;align-items:center;gap:6px;height:28px;border:0;border-radius:8px;padding:0 {6 if k else 12}px 0 12px;background:{bg};color:{fg};font-size:13px;font-weight:600;white-space:nowrap;flex:none;{extra}">{icon}<span>{label}</span>'+(cap(k,kind=='main') if k else '')+'</button>'
LIGHTS='<div aria-hidden="true" style="display:flex;gap:8px;flex:none;padding:0 4px"><i style="width:12px;height:12px;border-radius:50%;background:@off"></i><i style="width:12px;height:12px;border-radius:50%;background:@off"></i><i style="width:12px;height:12px;border-radius:50%;background:@off"></i></div>'
def seg(lst,label,extra='',dot=False,count=False):
    d='<i aria-hidden="true" style="width:8px;height:8px;border-radius:50%;background:{{ s.tint }};flex:none"></i>' if dot else ''
    n='<span style="color:@ink2;font-weight:500">{{ s.count }}</span>' if count else ''
    return f'<nav aria-label="{label}" style="display:flex;gap:2px;{extra}"><sc-for list="{{{{ {lst} }}}}" as="s" hint-placeholder-count="3"><button onClick="{{{{ s.go }}}}" aria-pressed="{{{{ s.on }}}}" style="display:flex;align-items:center;gap:6px;height:28px;border:0;border-radius:8px;padding:0 10px;background:{{{{ s.bg }}}};box-shadow:{{{{ s.shadow }}}};color:@ink;font-size:13px;font-weight:{{{{ s.w }}}};white-space:nowrap">{d}<span>{{{{ s.name }}}}</span>{n}</button></sc-for></nav>'
def side_rows(lst,label,dot=False,count=False):
    d='<i aria-hidden="true" style="width:8px;height:8px;border-radius:50%;background:{{ s.tint }};flex:none;margin:0 4px"></i>' if dot else ''
    n='<span style="color:@ink2;font-weight:500">{{ s.count }}</span>' if count else ''
    return f'<nav aria-label="{label}" style="display:flex;flex-direction:column;gap:4px"><sc-for list="{{{{ {lst} }}}}" as="s" hint-placeholder-count="3"><button onClick="{{{{ s.go }}}}" aria-pressed="{{{{ s.on }}}}" style="display:flex;align-items:center;gap:10px;width:100%;height:34px;border:0;border-radius:11px;padding:0 10px;background:{{{{ s.bg }}}};box-shadow:{{{{ s.shadow }}}};color:@ink;font-size:13px;font-weight:{{{{ s.w }}}};text-align:left">{d}<span style="flex:1;white-space:nowrap">{{{{ s.name }}}}</span>{n}</button></sc-for></nav>'
ROW='''<sc-for list="{{ rows }}" as="r" hint-placeholder-count="6"><button onClick="{{ r.open }}" aria-current="{{ r.cur }}" style="display:flex;align-items:center;gap:10px;width:100%;height:44px;flex:none;border:0;border-radius:12px;padding:0 10px;text-align:left;background:{{ r.bg }};color:@ink"><i aria-hidden="true" style="width:6px;height:6px;border-radius:50%;flex:none;background:{{ r.dot }}"></i><span aria-hidden="true" style="width:28px;height:28px;border-radius:8px;flex:none;display:flex;align-items:center;justify-content:center;background:{{ r.tint }};color:#fff;font-size:13px;font-weight:600">{{ r.initial }}</span><span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:2px"><span style="display:flex;gap:8px;align-items:baseline"><span style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:13px;font-weight:{{ r.w }}">{{ r.from }}</span><span style="font-size:12px;color:@ink2;flex:none">{{ r.time }}</span></span><span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:12px;color:@ink2"><span style="color:@ink;font-weight:{{ r.sw }}">{{ r.subj }}</span>&ensp;{{ r.snip }}</span></span></button></sc-for>'''
BODY='<div style="display:flex;flex-direction:column;gap:12px;font-size:14px;line-height:1.55"><sc-for list="{{ m.body }}" as="p" hint-placeholder-count="3"><p style="margin:0;text-wrap:pretty">{{ p }}</p></sc-for></div>'
IMGS='<sc-if value="{{ hideImgs }}" hint-placeholder-val="{{ true }}"><div style="display:flex;align-items:center;gap:8px;font-size:12px;color:@ink2"><span>Zdalne obrazki są zablokowane.</span>'+btn('images','Pokaż tutaj',kind='quiet')+'</div></sc-if><sc-if value="{{ showImgs }}" hint-placeholder-val="{{ false }}"><p style="margin:0;font-size:12px;line-height:28px;color:@ink2">Obrazki pokazane tylko w tej wiadomości.</p></sc-if>'
REPLY_BOX='<sc-if value="{{ reply }}" hint-placeholder-val="{{ false }}"><div style="background:@f0;border-radius:16px;padding:14px 16px 12px;display:flex;flex-direction:column;gap:10px"><label for="reply" style="font-size:12px;color:@ink2">Do: {{ m.from }}, z konta {{ m.acc }}</label><textarea id="reply" ref="{{ setTaRef }}" value="{{ text }}" onChange="{{ setText }}" rows="4" placeholder="Napisz odpowiedź" style="border:0;outline:0;resize:none;background:transparent;color:@ink;font-size:14px;line-height:1.55;padding:0"></textarea><div style="display:flex;flex-wrap:wrap;gap:8px;align-items:center">'+btn('aiReply','Szkic AI',kind='quiet')+btn('sendLater','Wyślij później',kind='quiet')+'<span style="flex:1"></span>'+btn('cancelReply','Anuluj','Esc')+btn('send','Wyślij','⌘↩',kind='main')+'</div></div></sc-if>'
EMPTY='''<sc-if value="{{ empty }}" hint-placeholder-val="{{ false }}"><div style="position:relative;flex:1;min-height:0;overflow:hidden;display:flex;flex-direction:column;justify-content:flex-end;align-items:flex-start;gap:8px;padding:40px;background:{{ grad }}"><svg aria-hidden="true" viewBox="-3 -3 106 106" width="560" height="560" fill="none" stroke="currentColor" stroke-width="6.4" style="position:absolute;right:-110px;top:-120px;opacity:.14"><path d="M7 28V23A16 16 0 0 1 23 7H28M72 7H77A16 16 0 0 1 93 23V28M93 72V77A16 16 0 0 1 77 93H72M28 93H23A16 16 0 0 1 7 77V72M36 7H64M93 36V64M64 93H36M7 64V36"/></svg><h2 style="margin:0;font-size:24px;font-weight:600;letter-spacing:-.015em">{{ emptyTitle }}</h2><p style="margin:0 0 8px;font-size:13px">Reszta jest w innych skrzynkach.</p>'''+btn('nextSplit','Następna skrzynka',kind='main')+'</div></sc-if>'
CMD='''<sc-if value="{{ cmd }}" hint-placeholder-val="{{ false }}"><div style="position:absolute;top:0;right:0;bottom:0;left:@cmdl;display:flex;justify-content:center;align-items:center;padding:20px;z-index:5"><div role="dialog" aria-label="Pasek poleceń" style="width:560px;max-width:100%;max-height:100%;overflow:hidden;background:@panel;border-radius:16px;box-shadow:@shadow">
<div style="display:flex;align-items:center;gap:12px;height:48px;padding:0 16px;border-bottom:1px solid @line;color:@ink2">'''+SEARCH+'''<label for="q" style="position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)">Szukaj lub wykonaj</label><input id="q" ref="{{ setQRef }}" autocomplete="off" value="{{ q }}" onChange="{{ setQ }}" placeholder="Szukaj w poczcie albo wpisz polecenie" style="flex:1;min-width:0;border:0;outline:0;background:transparent;color:@ink;font-size:17px;padding:0">'''+btn('closeCmd','Zamknij','Esc',kind='quiet')+'''</div><div style="padding:6px;max-height:420px;overflow-y:auto"><sc-for list="{{ commands }}" as="c" hint-placeholder-count="6"><button onClick="{{ c.run }}" data-sel="{{ c.sel }}" style="flex:none;display:flex;align-items:center;gap:12px;width:100%;height:34px;border:0;border-radius:10px;padding:0 10px;text-align:left;background:{{ c.bg }};color:@ink;font-size:13px;font-weight:500"><span style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">{{ c.label }}</span><sc-if value="{{ c.hasKey }}" hint-placeholder-val="{{ true }}">'''+cap('{{ c.key }}')+'''</sc-if></button></sc-for><sc-if value="{{ noCmd }}" hint-placeholder-val="{{ false }}"><p style="margin:0;padding:10px;font-size:13px;color:@ink2">Nic nie pasuje. Spróbuj nazwiska albo słowa z tematu.</p></sc-if></div></div></div></sc-if>'''
TOAST='''<sc-if value="{{ toast }}" hint-placeholder-val="{{ false }}"><div role="status" style="position:absolute;left:50%;bottom:14px;transform:translateX(-50%);z-index:4;display:flex;align-items:center;gap:10px;height:36px;box-sizing:border-box;border-radius:12px;padding:0 4px 0 12px;background:@panel;box-shadow:@bar;font-size:13px;white-space:nowrap"><span>{{ toast.msg }}</span>'''+btn('undo','Cofnij','Z')+'</div></sc-if>'
ROOT='<div ref="{{ setRoot }}" tabindex="0" onKeyDown="{{ key }}" aria-label="Poczta" style="outline:0;position:relative;width:1280px;height:800px;box-sizing:border-box;overflow:hidden;background:{{ grad }};color:@ink;font-family:-apple-system,BlinkMacSystemFont,Inter,sans-serif;font-size:13px;'
CARD='position:relative;flex:1;min-width:0;min-height:0;display:flex;background:@page;border-radius:10px;overflow:hidden;box-shadow:0 0 0 1px @line,@sh1;'
SEARCHBTN='<button onClick="{{ openCmd }}" style="display:flex;align-items:center;gap:8px;height:34px;width:220px;flex:none;border:0;border-radius:11px;padding:0 7px 0 12px;background:@f0;color:@ink2;font-size:13px;text-align:left">'+SEARCH+'<span style="flex:1;white-space:nowrap">Szukaj lub wykonaj</span>'+cap('⌘K')+'</button>'
TOP='<header style="display:flex;align-items:center;gap:16px;height:52px;flex:none;padding:0 2px">'+LIGHTS+seg('splits','Skrzynki',count=True,extra='flex:1;min-width:0;overflow-x:auto;padding:3px')+seg('accs','Konta',dot=True,extra='flex:none;padding:3px')+SEARCHBTN+'</header>'
SUB=lambda: '<div style="display:flex;align-items:center;gap:10px"><span aria-hidden="true" style="width:28px;height:28px;border-radius:8px;flex:none;display:flex;align-items:center;justify-content:center;background:{{ tint }};color:#fff;font-weight:600">{{ initial }}</span><span style="flex:1;min-width:0;display:flex;flex-direction:column"><strong style="font-size:13px;font-weight:600">{{ m.from }}</strong><span style="font-size:12px;color:@ink2">do mnie, konto {{ m.acc }}</span></span><span style="font-size:12px;color:@ink2">{{ m.time }}</span></div>'
SUMMARY='<p style="margin:0;background:@f0;border-radius:12px;padding:12px 14px;font-size:13px;line-height:1.5"><strong style="font-weight:600">W skrócie.</strong> {{ m.sum }}</p>'
OLDER='<sc-if value="{{ older }}" hint-placeholder-val="{{ true }}"><p style="margin:0;font-size:12px;color:@ink2">{{ olderText }}</p></sc-if>'
H1=lambda px: f'<h1 style="margin:0;font-size:{px}px;font-weight:600;line-height:1.25;letter-spacing:-.015em;text-wrap:balance">{{{{ m.subj }}}}</h1>'

A=ROOT+'display:flex;flex-direction:column;padding:0 10px 10px">'+TOP+'<main style="'+CARD+'flex-direction:column">'+'''<sc-if value="{{ listing }}" hint-placeholder-val="{{ @LISTING }}"><div style="flex:1;min-height:0;overflow-y:auto;padding:16px 16px 72px"><h1 style="position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)">Lista wiadomości</h1><div style="max-width:780px;margin:0 auto;display:flex;flex-direction:column;gap:2px">'''+ROW+'''</div></div></sc-if>
<sc-if value="{{ reading }}" hint-placeholder-val="{{ @READING }}"><div style="flex:1;min-height:0;overflow-y:auto;padding:20px 24px 72px"><article style="max-width:640px;margin:0 auto;display:flex;flex-direction:column;gap:16px"><div style="display:flex;align-items:center;gap:8px;color:@ink2;font-size:12px">'''+btn('back','Lista','Esc',kind='quiet',icon=BACK,extra='margin-left:-12px;')+'<span style="margin-left:auto">{{ pos }}</span></div>'+H1(24)+SUMMARY+OLDER+SUB()+BODY+IMGS+REPLY_BOX+'''</article></div></sc-if>'''+EMPTY+'''
<sc-if value="{{ noReply }}" hint-placeholder-val="{{ true }}"><div style="position:absolute;right:14px;bottom:14px;display:flex;gap:6px;height:36px;box-sizing:border-box;border-radius:12px;padding:4px;background:@panel;box-shadow:@bar">'''+btn('archive','Archiwizuj','E',icon=ARCH)+btn('snooze','Jutro','H',icon=CLOCK)+btn('startReply','Odpowiedz','R',kind='main',icon=REPLY)+'</div></sc-if>'+TOAST+'</main>'+CMD+'</div>'

B=ROOT+'display:flex;padding:10px 10px 10px 0">'+'''<aside style="width:240px;flex:none;box-sizing:border-box;display:flex;flex-direction:column;gap:14px;padding:6px 10px 0;min-height:0;overflow-y:auto">'''+LIGHTS+'<button onClick="{{ openCmd }}" style="display:flex;align-items:center;gap:8px;height:34px;flex:none;margin-top:6px;border:0;border-radius:11px;padding:0 7px 0 12px;background:@f0;color:@ink2;font-size:13px;text-align:left">'+SEARCH+'<span style="flex:1">Szukaj</span>'+cap('⌘K')+'</button><p style="margin:4px 0 -8px;padding:0 10px;font-size:12px;font-weight:600;color:@ink2">Skrzynki</p>'+side_rows('splits','Skrzynki',count=True)+'<p style="margin:4px 0 -8px;padding:0 10px;font-size:12px;font-weight:600;color:@ink2">Konta</p>'+side_rows('accs','Konta',dot=True)+'</aside><main style="'+CARD+'">'+'''<sc-if value="{{ has }}" hint-placeholder-val="{{ true }}"><section aria-label="Wiadomości" style="width:340px;flex:none;box-sizing:border-box;border-right:1px solid @line;overflow-y:auto;padding:8px;display:flex;flex-direction:column;gap:2px">'''+ROW+'''</section><article style="flex:1;min-width:0;display:flex;flex-direction:column"><div style="display:flex;align-items:center;gap:6px;padding:10px 16px;border-bottom:1px solid @line">'''+btn('archive','Archiwizuj','E',icon=ARCH)+btn('snooze','Jutro','H',icon=CLOCK)+'<span style="flex:1"></span><sc-if value="{{ noReply }}" hint-placeholder-val="{{ true }}">'+btn('startReply','Odpowiedz','R',kind='main',icon=REPLY)+'</sc-if></div><div style="flex:1;min-height:0;overflow-y:auto;padding:20px 28px 64px;display:flex;flex-direction:column;gap:16px">'+H1(20)+SUB()+SUMMARY+OLDER+BODY+IMGS+REPLY_BOX+'</div></article></sc-if>'+EMPTY+TOAST+'</main>'+CMD+'</div>'

C=ROOT+'display:flex;flex-direction:column;padding:0 10px 10px">'+TOP+'''<div style="flex:1;min-height:0;display:flex;gap:10px">
<aside style="width:220px;flex:none;display:flex;flex-direction:column;min-height:0;padding:4px 0"><p style="margin:0;padding:0 10px;font-size:24px;font-weight:600;letter-spacing:-.02em">{{ left }}</p><p style="margin:0 0 12px;padding:0 10px;font-size:12px;color:@ink2">do decyzji</p><div style="flex:1;min-height:0;overflow-y:auto;display:flex;flex-direction:column;gap:4px;padding:2px"><sc-for list="{{ queue }}" as="r" hint-placeholder-count="8"><button onClick="{{ r.open }}" aria-current="{{ r.on }}" style="display:block;width:100%;height:34px;flex:none;border:0;border-radius:11px;padding:0 10px;text-align:left;background:{{ r.bg }};box-shadow:{{ r.shadow }};color:@ink;font-size:13px;font-weight:{{ r.weight }};overflow:hidden;text-overflow:ellipsis;white-space:nowrap">{{ r.from }}</button></sc-for></div></aside>
<main style="'''+CARD+'''flex-direction:column"><sc-if value="{{ has }}" hint-placeholder-val="{{ true }}"><div style="flex:1;min-height:0;overflow-y:auto;padding:36px 40px 40px"><article style="max-width:640px;margin:0 auto;display:flex;flex-direction:column;gap:18px"><p style="margin:0;font-size:12px;color:@ink2">{{ m.from }}, konto {{ m.acc }}, {{ m.time }}</p>'''+H1(24)+'''<p style="margin:0;font-size:17px;line-height:1.5;text-wrap:pretty">{{ m.sum }}</p><div style="border-top:1px solid @line;padding-top:18px;display:flex;flex-direction:column;gap:14px">'''+OLDER+BODY+IMGS+'</div>'+REPLY_BOX+'''</article></div>
<footer style="flex:none;border-top:1px solid @line;display:flex;align-items:center;gap:6px;padding:12px 16px"><div style="flex:1;min-width:0;font-size:12px"><div style="color:@ink2">Następna</div><div style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap"><strong style="font-weight:600">{{ nextFrom }}</strong>&ensp;{{ nextSubj }}</div></div>'''+btn('archive','Archiwizuj','E',icon=ARCH)+btn('snooze','Jutro','H',icon=CLOCK)+'<sc-if value="{{ noReply }}" hint-placeholder-val="{{ true }}">'+btn('startReply','Odpowiedz','R',kind='main',icon=REPLY)+'</sc-if></footer></sc-if>'+EMPTY+TOAST.replace('bottom:14px','bottom:68px')+'</main></div>'+CMD+'</div>'

L=dict(ink='rgba(14,15,16,.90)',ink2='rgba(14,15,16,.66)',line='rgba(14,15,16,.10)',f0='rgba(14,15,16,.05)',f1='rgba(14,15,16,.09)',page='#ffffff',panel='#FAF9F5',main='#202321',maini='#FAF9F5',capm='rgba(255,255,255,.16)',cur='rgba(255,255,255,.85)',off='rgba(0,0,0,.20)',sh1='0 1px 3px rgba(0,0,0,.10)',bar='0 0 0 .5px rgba(0,0,0,.10),0 8px 24px rgba(0,0,0,.16),0 1px 3px rgba(0,0,0,.08)',shadow='0 0 0 .5px rgba(0,0,0,.12),0 18px 48px rgba(0,0,0,.22),0 3px 10px rgba(0,0,0,.10)')
D=dict(ink='rgba(255,255,255,.86)',ink2='rgba(255,255,255,.70)',line='rgba(255,255,255,.11)',f0='rgba(250,251,255,.07)',f1='rgba(250,251,255,.13)',page='#1A1C1E',panel='#262927',main='#FAF9F5',maini='#202321',capm='rgba(0,0,0,.10)',cur='rgba(250,251,255,.20)',off='rgba(255,255,255,.20)',sh1='0 0 0 0 transparent',bar='0 0 0 .5px rgba(255,255,255,.14),0 8px 24px rgba(0,0,0,.45),0 1px 3px rgba(0,0,0,.30)',shadow='0 0 0 .5px rgba(255,255,255,.20),0 18px 48px rgba(0,0,0,.55),0 3px 10px rgba(0,0,0,.30)')
FAM=dict(all=['#F4F1EA','#E4DDD2','#3A3631','#211F1C'],praca=['#F7EED2','#EBD592','#3D3420','#1E1A10'],prywatne=['#F7EEF3','#DDB4D2','#4A2A3A','#1F1520'],projekt=['#E6EDE3','#C4D3C0','#2F3B33','#171E1A'])
T={'A':A,'B':B,'C':C}
F={('A',0):('Main','Tafla, jasny: lista',{}),('A',1):('TaflaCiemny','Tafla, ciemny: otwarty wątek',{'open':True,'sel':1,'acc':'praca'}),
('B',0):('Kolumny','Kolumny, jasny: trzy kolumny',{}),('B',1):('KolumnyCiemny','Kolumny, ciemny: odpowiadanie',{'acc':'projekt','sel':3,'reply':True,'text':'Cześć Helena, sprawdzam to teraz. Prześlij mi proszę identyfikator jednego z odrzuconych żądań, bez klucza.'}),
('C',0):('Kolejka','Kolejka, jasny: decyzja',{}),('C',1):('KolejkaCiemny','Kolejka, ciemny: pasek poleceń',{'acc':'prywatne','sel':2,'cmd':True})}
boards={};order=[]
for (d,t),(fn,title,seed) in F.items():
    v=dict(D if t else L); v['cmdl']='240px' if d=='B' else '0px'
    grad={k:f'linear-gradient(145deg,{c[2*t]},{c[2*t+1]})' for k,c in FAM.items()}
    s=(T[d]+'\x00'+LOGIC).replace('@GRAD',json.dumps(grad)).replace('@SEEDCMD',json.dumps(bool(seed.get('cmd')))).replace('@SEEDREPLY',json.dumps(bool(seed.get('reply')))).replace('@SEED',json.dumps(seed,ensure_ascii=False))
    o=seed.get('open',False); s=s.replace('@LISTING','false' if o else 'true').replace('@READING','true' if o else 'false')
    s=re.sub(r'@([a-z]+[0-9]?)\b',lambda m:v[m[1]],s)
    html,js=s.split('\x00')
    open(f'project/{fn}.dc.html','w').write(f'''<!doctype html>
<html lang="pl">
<head>
<meta charset="utf-8">
<title>{title}</title>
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
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":1280,"height":800}}}}'>
{js}</script>
</body>
</html>
''')
    y={'A':0,'B':1220,'C':2440}[d]
    boards[fn+'.dc.html']=dict(x=t*1360,y=y,w=1280,h=800,title=title,is_interactive=True); order.append(fn+'.dc.html')
notes={'t'+d:dict(x=0,y=y-260,text=x,kind='title1',maxW=2640) for d,y,x in [('A',0,'A. Tafla: jedna karta, bez paska bocznego'),('B',1220,'B. Kolumny: pasek boczny, lista, wątek'),('C',2440,'C. Kolejka: skrót na początku, jedna decyzja po drugiej')]}
json.dump(dict(v=3,createdOnFiles=dict(v=1,at=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')),title='Klient poczty: kierunki',launch=dict(view='canvas'),pages=[],boards=boards,order=order,notes=notes,designSystems=[]),open('project/canvas.json','w'),ensure_ascii=False,indent=1)
