(() => {
  "use strict";
  const KEY = "tattooui-build-bundle-state-v1";
  const ATTR_KEY = "tattooui-bundle-attribution-v1";
  const DEFAULT_OFFERS = [
    { id: "3", quantity: 3, price: 139, enabled: true, name: "3 تاتو", description: "اختار 3 تصاميم على ذوقك", badge: "", popular: false, gift: { enabled: true, type: "surprise", text: "هدية مفاجأة مجانية" } },
    { id: "5", quantity: 5, price: 159, enabled: true, name: "5 تاتو", description: "اختار 5 تصاميم على ذوقك", badge: "الأكثر طلباً · أفضل قيمة", popular: true, gift: { enabled: true, type: "surprise", text: "هدية مفاجأة مجانية" } },
    { id: "7", quantity: 7, price: 199, enabled: true, name: "7 تاتو", description: "اختار 7 تصاميم على ذوقك", badge: "", popular: false, gift: { enabled: true, type: "surprise", text: "هدية مفاجأة مجانية" } }
  ];
  let config = { offers: DEFAULT_OFFERS, popup: { enabled: false, delay: 7000, frequency: "session" } };
  let state = { offerId: null, selected: [], step: "offers" };
  let baseRender = null;
  let configLoaded = false;
  let popupTimer = null;

  const escapeHtml = value => String(value ?? "").replace(/[&<>"']/g, c => ({ "&":"&amp;", "<":"&lt;", ">":"&gt;", '"':"&quot;", "'":"&#39;" }[c]));
  const money = value => Number(value || 0).toLocaleString("fr-MA") + " DH";
  const offer = id => config.offers.find(o => String(o.id) === String(id) && o.enabled);
  const activeOffers = () => config.offers.filter(o => o.enabled && Number(o.quantity) > 0 && Number(o.price) > 0);
  function saveState(){ try{ localStorage.setItem(KEY, JSON.stringify(state)); }catch(_){} }
  function loadState(){ try{ const s=JSON.parse(localStorage.getItem(KEY)||"null"); if(s&&Array.isArray(s.selected)) state=s; }catch(_){} }
  function captureAttribution(){
    const params = new URLSearchParams(location.hash.split("?")[1] || location.search || "");
    const keys = ["utm_source","utm_medium","utm_campaign","utm_content","utm_term"];
    const found={}; keys.forEach(k=>{const v=params.get(k);if(v)found[k]=v});
    if(Object.keys(found).length)try{localStorage.setItem(ATTR_KEY,JSON.stringify(found))}catch(_){}
    try{return JSON.parse(localStorage.getItem(ATTR_KEY)||"{}")}catch(_){return{}}
  }
  function trackOnce(name,extra={}){try{const key="tattooui-bundle-event-once:"+name+":"+String(extra.offer_id||extra.offer||"");if(sessionStorage.getItem(key))return;sessionStorage.setItem(key,"1");track(name,extra)}catch(_){track(name,extra)}}
  function track(name, extra={}){
    const allowed=["bundle_landing_view","bundle_offer_view","bundle_offer_selected","bundle_selection_started","bundle_item_selected","bundle_item_removed","bundle_selection_completed","bundle_upgrade_viewed","bundle_upgrade_accepted","bundle_upgrade_declined","bundle_checkout_started","bundle_checkout_completed","bundle_order_confirmed","bundle_abandoned"];
    if(!allowed.includes(name))return;
    const attribution=captureAttribution();
    let sessionId="";try{sessionId=sessionStorage.getItem("tattooui-bundle-session")||((typeof crypto!=="undefined"&&crypto.randomUUID)?crypto.randomUUID():"bundle-"+Date.now());sessionStorage.setItem("tattooui-bundle-session",sessionId)}catch(_){}
    const payload={event_name:name,offer_id:String(extra.offer_id||extra.offer||state.offerId||""),quantity:Number(extra.quantity||offer(state.offerId)?.quantity||0)||null,price:Number(extra.price||offer(state.offerId)?.price||0)||null,session_id:sessionId,product_id:extra.product_id||null,selected_count:Number(extra.selected_count||0)||null,...attribution};
    try{const url=SUPABASE_URL+"/rest/v1/rpc/track_bundle_event";fetch(url,{method:"POST",headers:{apikey:SUPABASE_KEY,Authorization:"Bearer "+SUPABASE_KEY,"Content-Type":"application/json"},body:JSON.stringify({p_event:payload}),keepalive:true}).catch(()=>{})}catch(_){}
    try{if(typeof window.fbq==="function")window.fbq("trackCustom",name,extra)}catch(_){}
  }
  async function loadConfig(){
    if(configLoaded)return;
    configLoaded=true;
    try{
      const rows=await supabaseRest("site_settings?select=bundle_system_config&id=eq.true&limit=1");
      const raw=rows?.[0]?.bundle_system_config;
      if(raw&&Array.isArray(raw.offers)&&raw.offers.length) config={...config,...raw,offers:raw.offers};
    }catch(e){console.warn("Bundle config unavailable; using defaults",e)}
  }
  function page(){
    const current=offer(state.offerId);
    const productsAvailable=(products||[]).filter(p=>p.status==="active"&&Number(p.stock)>0&&p.dbId);
    const categories=[...new Set(productsAvailable.map(p=>p.cat||"Tattoo"))].sort();
    const query=state.query||"";
    const category=state.category||"all";
    const filtered=productsAvailable.filter(p=>(!query||[p.name,p.cat,...(p.tags||[])].join(" ").toLowerCase().includes(query.toLowerCase()))&&(category==="all"||p.cat===category));
    const availableIds = new Set(productsAvailable.map(p=>String(p.dbId)));
    state.selected = [...new Set((state.selected||[]).map(String).filter(id=>availableIds.has(id)))];
    saveState();
    const selectedProducts=productsAvailable.filter(p=>state.selected.includes(String(p.dbId)));
    const qty=current?Number(current.quantity):0;
    const complete=current&&state.selected.length===qty;
    const progress=current?Math.min(100,state.selected.length/qty*100):0;
    return '<div class="view active bundle-builder-page" dir="rtl" lang="ar"><main class="bundle-builder-wrap">'+
      '<header class="bundle-builder-head"><a class="bundle-back" href="#/">← رجوع للموقع</a><div class="bundle-kicker">TATTO✦OUI · BUILD YOUR BUNDLE</div><h1>بني الباقة ديالك ✨</h1><p>اختار الباقة، ومن بعد اختار التاتو اللي عجبوك. والهدية علينا 🎁</p></header>'+
      (state.step==="offers"||!current?'<section class="bundle-offer-list"><h2>اختار الباقة اللي تناسبك</h2>'+activeOffers().map(o=>'<button class="bundle-offer-card '+(o.popular?"popular":"")+'" data-offer="'+escapeHtml(o.id)+'"><span class="bundle-offer-badge">'+escapeHtml(o.badge||"")+'</span><span class="bundle-offer-copy"><b>'+escapeHtml(o.name||o.quantity+" تاتو")+'</b><small>'+escapeHtml(o.description||"اختار تصاميمك المفضلة")+'</small><small class="bundle-gift-copy">'+(o.gift?.enabled?"🎁 "+escapeHtml(o.gift.text||"هدية مجانية مع الباقة"):"")+'</small></span><strong>'+money(o.price)+'</strong></button>').join("")+'</section>':'')+
      (state.step==="select"&&current?'<section class="bundle-select-section"><div class="bundle-selected-offer"><div><b>'+escapeHtml(current.name||qty+" تاتو")+'</b><small>'+money(current.price)+' · '+(current.gift?.enabled?"🎁 "+escapeHtml(current.gift.text||"هدية مجانية"):"")+'</small></div><button type="button" id="bundleChangeOffer">تبديل الباقة</button></div><div class="bundle-progress"><div class="bundle-progress-copy"><b>'+state.selected.length+' / '+qty+' مختارين</b><span>'+(complete?"كملتي الباقة ديالك! 🎉":"باقي ليك "+(qty-state.selected.length)+" باش تكمل الباقة")+'</span></div><div class="bundle-progress-track"><span style="width:'+progress+'%"></span></div></div><div class="bundle-tools"><input id="bundleSearch" placeholder="قلب على تاتو..." value="'+escapeHtml(query)+'"><select id="bundleCategory"><option value="all">جميع التصاميم</option>'+categories.map(c=>'<option value="'+escapeHtml(c)+'" '+(category===c?"selected":"")+'>'+escapeHtml(c)+'</option>').join("")+'</select></div><div class="bundle-product-grid">'+filtered.map(p=>'<button type="button" class="bundle-product '+(state.selected.includes(String(p.dbId))?"selected":"")+'" data-product="'+escapeHtml(p.dbId)+'" '+(!state.selected.includes(String(p.dbId))&&state.selected.length>=qty?"disabled":"")+'><img src="'+escapeHtml(p.images?.[0]?.src||"")+'" alt="'+escapeHtml(p.name)+'" loading="lazy"><span class="bundle-product-name">'+escapeHtml(p.name)+'</span><span class="bundle-check">'+(state.selected.includes(String(p.dbId))?"✓":"+")+'</span></button>').join("")+'</div><div class="bundle-selected-chips">'+selectedProducts.map(p=>'<span>'+escapeHtml(p.name)+' <button data-remove="'+escapeHtml(p.dbId)+'" aria-label="حذف">×</button></span>').join("")+'</div><div class="bundle-bottom-cta"><div><b>'+money(current.price)+'</b><small>'+state.selected.length+' / '+qty+' تاتو</small></div><button type="button" id="bundleContinue" '+(!complete?"disabled":"")+'>'+ (complete?"كمّل الطلب ديالك":"اختار "+(qty-state.selected.length)+" تاتو آخرين") +'</button></div></section>':'')+
      '</main></div>';
  }
  const css = document.createElement("style");
  css.textContent = '.bundle-builder-page{background:#f6f5f1;min-height:100vh;color:#171717}.bundle-builder-wrap{max-width:1120px;margin:0 auto;padding:24px 16px 130px}.bundle-builder-head{text-align:center;padding:28px 0 24px}.bundle-builder-head h1{font-size:clamp(30px,7vw,54px);margin:12px 0}.bundle-builder-head p{color:#666;line-height:1.7}.bundle-kicker{font-size:11px;letter-spacing:.15em;font-weight:900}.bundle-back{display:inline-block;color:#555;text-decoration:none;font-weight:700}.bundle-offer-list{max-width:720px;margin:auto}.bundle-offer-list h2{font-size:22px;margin:10px 0 18px}.bundle-offer-card{display:flex;width:100%;align-items:center;justify-content:space-between;gap:14px;text-align:right;background:#fff;border:1px solid #dedbd4;border-radius:18px;padding:18px;margin:12px 0;color:#111;cursor:pointer}.bundle-offer-card.popular{border:2px solid #18814a;background:#f0faf3;box-shadow:0 8px 24px #16834b18}.bundle-offer-copy{display:grid;gap:7px;flex:1}.bundle-offer-copy b{font-size:18px}.bundle-offer-copy small{color:#777;font-size:12px}.bundle-offer-copy .bundle-gift-copy{color:#167341;font-weight:800}.bundle-offer-card>strong{font-size:24px;white-space:nowrap}.bundle-offer-badge{font-size:10px;font-weight:900;color:#16814a;min-width:75px}.bundle-select-section{margin-top:22px}.bundle-selected-offer{display:flex;justify-content:space-between;align-items:center;gap:12px;background:white;border:1px solid #e3e0d9;border-radius:14px;padding:14px}.bundle-selected-offer div{display:grid;gap:5px}.bundle-selected-offer small{color:#777}.bundle-selected-offer button{background:#eee;border:0;border-radius:9px;padding:10px;font-weight:800}.bundle-upgrade-card{display:flex;align-items:center;justify-content:space-between;gap:12px;background:#fff8e8;border:1px solid #f1d7a4;border-radius:14px;padding:14px;margin-top:12px}.bundle-upgrade-card div{display:grid;gap:5px}.bundle-upgrade-card small{color:#805b16;font-size:12px}.bundle-upgrade-actions{display:flex;gap:7px;flex-wrap:wrap}.bundle-upgrade-actions button{background:#171717;color:#fff;border:0;border-radius:10px;padding:11px 14px;font-weight:900;white-space:nowrap}.bundle-upgrade-actions .bundle-upgrade-decline{background:#e9e5dd;color:#333}.bundle-progress{margin:18px 0;background:#fff;border-radius:14px;padding:15px}.bundle-progress-copy{display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap}.bundle-progress-copy span{color:#777;font-size:13px}.bundle-progress-track{height:7px;background:#e9e6df;border-radius:20px;overflow:hidden;margin-top:12px}.bundle-progress-track span{display:block;height:100%;background:#16814a;transition:width .2s}.bundle-tools{display:grid;grid-template-columns:1fr 220px;gap:10px;margin:16px 0}.bundle-tools input,.bundle-tools select{min-height:48px;padding:12px;border:1px solid #ddd;border-radius:11px;background:#fff}.bundle-product-grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px}.bundle-product{position:relative;border:1px solid #ddd;border-radius:13px;padding:0;overflow:hidden;background:white;color:#111;text-align:right;cursor:pointer;min-width:0}.bundle-product img{display:block;width:100%;aspect-ratio:1;object-fit:cover;background:#eee}.bundle-product-name{display:block;padding:10px 36px 10px 10px;font-weight:800;font-size:13px;overflow-wrap:anywhere}.bundle-check{position:absolute;right:9px;bottom:8px;width:24px;height:24px;border-radius:50%;display:grid;place-items:center;background:#eee;font-weight:900}.bundle-product.selected{border:2px solid #16814a;box-shadow:0 0 0 2px #16814a20}.bundle-product.selected .bundle-check{background:#16814a;color:white}.bundle-product:disabled{opacity:.48;cursor:not-allowed}.bundle-selected-chips{display:flex;flex-wrap:wrap;gap:7px;margin:14px 0}.bundle-selected-chips span{background:#e9f5ed;border:1px solid #c7e4d1;border-radius:999px;padding:7px 10px;font-size:12px;font-weight:800}.bundle-selected-chips button{border:0;background:transparent;font-weight:900;margin-right:4px}.bundle-bottom-cta{position:fixed;bottom:calc(12px + env(safe-area-inset-bottom));left:14px;right:14px;z-index:90;display:flex;align-items:center;justify-content:space-between;gap:12px;background:#fff;border:1px solid #ddd;border-radius:16px;padding:10px 12px;box-shadow:0 7px 28px #0002}.bundle-bottom-cta div{display:grid;gap:4px}.bundle-bottom-cta b{font-size:18px}.bundle-bottom-cta small{color:#777;font-size:11px}.bundle-bottom-cta button{border:0;border-radius:12px;background:#16814a;color:#fff;padding:13px 16px;font-weight:900;min-height:48px}.bundle-bottom-cta button:disabled{background:#ddd;color:#777}.bundle-builder-page[dir=rtl] .bundle-offer-card{text-align:right}@media(max-width:800px){.bundle-product-grid{grid-template-columns:repeat(3,minmax(0,1fr))}}@media(max-width:560px){.bundle-builder-wrap{padding:14px 12px 130px}.bundle-product-grid{grid-template-columns:repeat(2,minmax(0,1fr));gap:9px}.bundle-tools{grid-template-columns:1fr}.bundle-offer-card{padding:13px}.bundle-offer-card>strong{font-size:21px}.bundle-offer-copy b{font-size:15px}.bundle-bottom-cta{left:9px;right:9px;padding:8px 9px}.bundle-bottom-cta button{padding:11px 10px;font-size:12px}.bundle-progress-copy{display:grid;gap:6px}}';
  document.head.appendChild(css);

  function bind(){
    document.querySelectorAll("[data-offer]").forEach(el=>el.onclick=()=>{
      const chosen=offer(el.dataset.offer);if(!chosen)return;
      state.offerId=String(chosen.id);state.selected=[];state.completedAt=null;state.upgradeDeclined=null;state.step="select";state.query="";state.category="all";saveState();
      track("bundle_offer_selected",{offer_id:state.offerId,quantity:chosen.quantity,price:chosen.price});
      track("bundle_selection_started",{offer_id:state.offerId,quantity:chosen.quantity,price:chosen.price});render();
    });
    const change=document.getElementById("bundleChangeOffer");if(change)change.onclick=()=>{state.step="offers";state.selected=[];saveState();render()};
    const search=document.getElementById("bundleSearch");if(search)search.oninput=()=>{state.query=search.value;const pos=search.selectionStart;render();const next=document.getElementById("bundleSearch");next?.focus();next?.setSelectionRange(pos,pos)};
    const category=document.getElementById("bundleCategory");if(category)category.onchange=()=>{state.category=category.value;render()};
    document.querySelectorAll("[data-product]").forEach(el=>el.onclick=()=>{
      const id=el.dataset.product;const current=offer(state.offerId);if(!current)return;
      if(state.selected.includes(id))state.selected=state.selected.filter(x=>x!==id);
      else if(state.selected.length<Number(current.quantity))state.selected=[...state.selected,id];
      saveState();track(state.selected.includes(id)?"bundle_item_selected":"bundle_item_removed",{offer_id:state.offerId,quantity:current.quantity,price:current.price,product_id:id});render();
    });
    document.querySelectorAll("[data-remove]").forEach(el=>el.onclick=()=>{const current=offer(state.offerId);state.selected=state.selected.filter(x=>x!==el.dataset.remove);saveState();track("bundle_item_removed",{offer_id:state.offerId,quantity:current?.quantity,price:current?.price,product_id:el.dataset.remove});render()});
    const cont=document.getElementById("bundleContinue");if(cont)cont.onclick=()=>{
      const current=offer(state.offerId);
      const availableIds=new Set((products||[]).filter(p=>p.status==="active"&&Number(p.stock)>0&&p.dbId).map(p=>String(p.dbId)));
      state.selected=[...new Set((state.selected||[]).map(String).filter(id=>availableIds.has(id)))];
      if(!current||state.selected.length!==Number(current.quantity)||new Set(state.selected).size!==Number(current.quantity)){saveState();render();return;}
      if(cart.some(x=>x.bundleOffer)){toast("مايمكنش تجمع عرض 2+1 مع باقة Build Your Bundle. حذف عرض 2+1 أو كمّل به بوحدو.");return}
      const groupId="bundle-"+Date.now().toString(36);
      const selected=products.filter(p=>state.selected.includes(String(p.dbId)));
      if(selected.some(p=>cart.some(x=>!x.bundleGroupId&&x.id===p.id))){toast("شي تاتو من اختيارك موجود فالسلة، حذفو قبل ما تكمل الباقة.");return}
      cart=cart.filter(x=>!x.bundleGroupId)
      selected.forEach(p=>{
        cart.push({id:p.id,qty:1,bundleOfferId:String(current.id),bundleGroupId:groupId,bundleQuantity:Number(current.quantity),bundlePrice:Number(current.price),bundleGiftEnabled:!!current.gift?.enabled,bundleGiftText:String(current.gift?.text||"هدية مجانية")});
      });
      if(selected.some(p=>cart.find(x=>x.id===p.id)?.bundleGroupId!==groupId)){return}
      state.completedAt=Date.now();localStorage.setItem("tattooui-cart",JSON.stringify(cart));saveState();track("bundle_selection_completed",{offer_id:state.offerId,quantity:current.quantity,price:current.price,selected_count:state.selected.length});track("bundle_checkout_started",{offer_id:state.offerId,quantity:current.quantity,price:current.price,selected_count:state.selected.length});
      const attribution=captureAttribution();try{localStorage.setItem("tattooui-bundle-attribution-v1",JSON.stringify(attribution))}catch(_){}
      location.hash="/checkout";window.scrollTo(0,0);
    };
  }
  function renderBundle(){
    const host=document.getElementById("app");if(host)host.innerHTML=page();bind();
    const current=offer(state.offerId);if(!current)return;
    const next=activeOffers().filter(o=>Number(o.quantity)>Number(current.quantity)).sort((a,b)=>Number(a.quantity)-Number(b.quantity))[0];
    const summary=document.querySelector(".bundle-selected-offer");if(!summary||!next||String(state.upgradeDeclined)===String(current.id))return;
    const delta=Number(next.price)-Number(current.price);
    trackOnce("bundle_upgrade_viewed",{offer_id:current.id,quantity:current.quantity,price:current.price});
    const card=document.createElement("div");card.className="bundle-upgrade-card";card.dir="rtl";
    card.innerHTML='<div><b>🤩 ترقية الباقة</b><small>'+(delta>0?'زيد '+escapeHtml(money(delta))+' وخد '+(Number(next.quantity)-Number(current.quantity))+' تاتو آخرين':delta===0?'زيد '+(Number(next.quantity)-Number(current.quantity))+' تاتو آخرين بنفس الثمن':'وفر '+escapeHtml(money(-delta))+' وخد '+(Number(next.quantity)-Number(current.quantity))+' تاتو آخرين')+'</small></div><div class="bundle-upgrade-actions"><button type="button" class="bundle-upgrade-accept">ترقية الباقة</button><button type="button" class="bundle-upgrade-decline">لا، شكراً</button></div>';
    card.querySelector(".bundle-upgrade-accept").onclick=()=>{state.offerId=String(next.id);state.completedAt=null;state.upgradeDeclined=null;state.selected=[...new Set((state.selected||[]).map(String))].slice(0,Number(next.quantity));state.step="select";saveState();track("bundle_upgrade_accepted",{offer_id:next.id,quantity:next.quantity,price:next.price,selected_count:state.selected.length});renderBundle()};card.querySelector(".bundle-upgrade-decline").onclick=()=>{state.upgradeDeclined=String(current.id);saveState();track("bundle_upgrade_declined",{offer_id:current.id,quantity:current.quantity,price:current.price});card.remove()};
    summary.insertAdjacentElement("afterend",card);
  }
  function appEl(){return document.getElementById("app")}
  function routeBundle(){const path=location.hash.replace(/^#/, "").split("?")[0];return path==="/bundle"}
  function patchRender(){
    if(typeof render!=="function")return;
    baseRender=render;
    render=function(){
      const hash=location.hash||"#/";
      if(hash.startsWith("#/bundle")){
        if(popupTimer){clearTimeout(popupTimer);popupTimer=null;}
        const params=new URLSearchParams(hash.split("?")[1]||"");
        const quantity=params.get("offer");
        if(quantity&&activeOffers().some(o=>String(o.id)===quantity||String(o.quantity)===quantity)){const chosen=activeOffers().find(o=>String(o.id)===quantity||String(o.quantity)===quantity);if(String(state.offerId)!==String(chosen.id)){state.offerId=chosen.id;state.selected=[];state.completedAt=null;state.upgradeDeclined=null;}state.selected=state.selected.slice(0,Number(chosen.quantity));state.step="select";saveState()}
        trackOnce("bundle_landing_view",{offer_id:state.offerId});
        if(state.step==="select"&&offer(state.offerId))trackOnce("bundle_offer_view",{offer_id:state.offerId,quantity:offer(state.offerId).quantity,price:offer(state.offerId).price});
        renderBundle();applyLanguage?.();return;
      }
      baseRender();
      if(hash==="#/"||hash==="#"){
        addHomepageEntry();
        maybePopup();
      }else if(popupTimer){clearTimeout(popupTimer);popupTimer=null;}
    };
  }
  function addHomepageEntry(){
    const main=document.querySelector("#app .view.active main");
    if(!main||main.querySelector(".bundle-home-entry"))return;
    const entry=document.createElement("section");entry.className="bundle-home-entry";entry.dir="rtl";
    entry.innerHTML='<div><b>عرض خاص 🎁</b><span>اختار الباقة ديالك وصمّمها بالتاتو اللي عجبوك</span></div><a href="#/bundle">بني الباقة ديالك</a>';
    entry.style.cssText="display:flex;align-items:center;justify-content:space-between;gap:14px;padding:18px;margin:12px 14px;background:#f0faf3;border:1px solid #b7d9c4;border-radius:15px;color:#111";
    main.prepend(entry);
  }
  function popupStorage(){return config.popup.frequency==="visitor"?localStorage:sessionStorage}
  function maybePopup(){
    if(!config.popup?.enabled||!(location.hash==="#"||location.hash==="#/")){if(popupTimer){clearTimeout(popupTimer);popupTimer=null;}return;}
    if(popupStorage().getItem("tattooui-bundle-popup-dismissed"))return;
    if(document.getElementById("bundlePopup")||popupTimer)return;
    popupTimer=setTimeout(()=>{
      popupTimer=null;
      if(!(location.hash==="#"||location.hash==="#/")||popupStorage().getItem("tattooui-bundle-popup-dismissed"))return;
      const overlay=document.createElement("div");overlay.id="bundlePopup";overlay.dir="rtl";overlay.style.cssText="position:fixed;inset:0;z-index:120;background:#0007;display:grid;place-items:center;padding:18px";
      overlay.innerHTML='<div style="max-width:420px;width:100%;background:white;border-radius:20px;padding:24px;position:relative;text-align:center"><button id="bundlePopupClose" style="position:absolute;top:10px;left:10px;background:#eee;border:0;border-radius:50%;width:36px;height:36px">×</button><div style="font-size:28px">🎁</div><h2>عرض خاص من Tattooui</h2><p>اختار الباقة ديالك، واختار التاتو اللي عجبوك، واستافد من هدية مجانية</p><a href="#/bundle" style="display:inline-block;background:#111;color:#fff;padding:14px 20px;border-radius:12px;text-decoration:none;font-weight:900">بني الباقة ديالك</a></div>';
      document.body.appendChild(overlay);
      const dismiss=()=>{overlay.remove();popupStorage().setItem("tattooui-bundle-popup-dismissed","1")};
      overlay.querySelector("#bundlePopupClose").onclick=dismiss;
      overlay.querySelector("a").onclick=()=>popupStorage().setItem("tattooui-bundle-popup-dismissed","1");
      overlay.onclick=e=>{if(e.target===overlay)dismiss()};
    },Math.max(1000,Number(config.popup.delay||7000)));
  }
  function patchCart(){
    const originalSubtotal=cartSubtotal;
    cartSubtotal=function(){
      const groups=new Map();
      cart.forEach(row=>{if(row.bundleGroupId&&!groups.has(row.bundleGroupId))groups.set(row.bundleGroupId,{rows:cart.filter(x=>x.bundleGroupId===row.bundleGroupId),price:Number(row.bundlePrice||0)});});
      let total=Number(originalSubtotal()||0);
      for(const group of groups.values()){const regular=group.rows.reduce((sum,row)=>{const p=products.find(x=>x.id===row.id);return sum+Number(p?.price||0)*Number(row.qty||0)},0);total+=group.price-regular;}
      return Math.max(0,total);
    };
    const originalCheckout=checkoutView;
    checkoutView=function(){
      let html=originalCheckout();
      cart.filter(r=>r.bundleGroupId).forEach(r=>{
        const p=products.find(x=>x.id===r.id);if(!p)return;
        const share=cart.filter(x=>x.bundleGroupId===r.bundleGroupId).sort((a,b)=>a.id-b.id);
        const totalPrice=Number(r.bundlePrice||0);
        const regular=share.reduce((s,x)=>{const px=products.find(y=>y.id===x.id);return s+Number(px?.price||0)},0);
        const shareIndex=share.findIndex(x=>x.id===r.id);const itemShare=regular>0?(shareIndex===share.length-1?Math.round((totalPrice-share.slice(0,-1).reduce((sum,x)=>{const px=products.find(y=>y.id===x.id);return sum+Math.round(totalPrice*Number(px?.price||0)/regular*100)/100},0))*100)/100:Math.round(totalPrice*Number(p.price)/regular*100)/100):0;
        const lineReg=new RegExp('(<b id="checkout-line-'+p.id+'">)[^<]*(</b>)');
        const idStart=html.indexOf('id="checkout-item-'+p.id+'"');
        if(idStart>=0){
          const itemEnd=html.indexOf('</div></div></div>',idStart);
          const end=itemEnd>idStart?itemEnd+18:html.length;
          let itemHtml=html.slice(idStart,end);
          itemHtml=itemHtml.replace(/<div class="checkout-qty">[\s\S]*?<\/div>/,'<div class="checkout-item-meta" style="color:#16814b;font-weight:800">ضمن الباقة '+r.bundleQuantity+' تاتو</div>');
          itemHtml=itemHtml.replace(/<button class="checkout-remove"[^>]*>[\s\S]*?<\/button>/,'');
          html=html.slice(0,idStart)+itemHtml+html.slice(end);
        }
      });
      const groups=[...new Map(cart.filter(r=>r.bundleGroupId).map(r=>[r.bundleGroupId,r])).values()];
      const giftRows=groups.filter(g=>g.bundleGiftEnabled).map(g=>'<div class="order-line"><span>🎁 '+escapeHtml(g.bundleGiftText||"هدية مجانية")+'</span><b>مجاني</b></div>').join("");
      const subtotalPos=html.indexOf('id="checkout-subtotal"');
      if(groups.length&&subtotalPos>=0){const rowStart=html.lastIndexOf('<div class="order-line">',subtotalPos);if(rowStart>=0)html=html.slice(0,rowStart)+giftRows+'<div style="text-align:center;margin:10px 0"><a href="#/bundle" style="display:inline-block;padding:10px 14px;border:1px solid #ddd;border-radius:10px;text-decoration:none;color:#111;font-weight:800">تعديل الباقة ديالي</a></div>'+html.slice(rowStart);}
      return html;
    };
    const originalRenderCart=renderCart;
    renderCart=function(){
      originalRenderCart();
      const box=document.getElementById("cartItems");if(!box)return;
      const rows=[...cart];
      rows.forEach((row,index)=>{
        if(!row.bundleGroupId)return;
        const p=products.find(x=>x.id===row.id),el=box.children[index];if(!p||!el)return;
        const group=rows.filter(x=>x.bundleGroupId===row.bundleGroupId).sort((a,b)=>a.id-b.id);
        const regular=group.reduce((sum,x)=>{const product=products.find(y=>y.id===x.id);return sum+Number(product?.price||0)},0);
        const shareIndex=group.findIndex(x=>x.id===row.id);
        const share=regular>0?(shareIndex===group.length-1?Math.round((Number(row.bundlePrice||0)-group.slice(0,-1).reduce((sum,x)=>{const product=products.find(y=>y.id===x.id);return sum+Math.round(Number(row.bundlePrice||0)*Number(product?.price||0)/regular*100)/100},0))*100)/100:Math.round(Number(row.bundlePrice||0)*Number(p.price)/regular*100)/100):0;
        const desc=el.querySelector("p");if(desc)desc.textContent="ضمن باقة "+row.bundleQuantity+" تاتو";
        const price=el.querySelector("b");if(price)price.textContent=cartMoney(share);const controls=el.querySelector(".mini-qty");if(controls)controls.outerHTML='<div class="mini-qty"><span class="mini-qty-count">ضمن الباقة · '+row.bundleQuantity+' تاتو</span><a href="#/bundle" style="font-size:11px;font-weight:800">تعديل</a></div>';
      });
      const subtotal=cartSubtotal();const sub=document.getElementById("cartSubtotal");if(sub)sub.textContent=cartMoney(subtotal);
      const shipping=document.getElementById("cart-shipping");if(shipping)shipping.outerHTML=deliveryMarkup(subtotal,"cart-shipping");
      const nudge=document.getElementById("cartFreeDeliveryNudge");if(nudge)nudge.innerHTML=freeDeliveryNudgeMarkup(subtotal,"cart-free-delivery-progress");
    };
    const originalSubmit=submitOrder;
    submitOrder=async function(e){
      const oldFetch=window.fetch;
      window.fetch=async function(url,opts){
        if(String(url).includes("place-cod-order")&&opts?.body){
          try{
            const body=JSON.parse(opts.body);const groups=new Map();
            cart.filter(r=>r.bundleGroupId).forEach(r=>{if(!groups.has(r.bundleGroupId))groups.set(r.bundleGroupId,r)});
            const items=body.order?.p_items||[];
            items.forEach(item=>{const product=products.find(p=>String(p.dbId)===String(item.product_id));const row=product?cart.find(r=>Number(r.id)===Number(product.id)):null;if(row?.bundleGroupId){item.bundle_offer_id=row.bundleOfferId;item.bundle_group_id=row.bundleGroupId;item.bundle_quantity=row.bundleQuantity;item.bundle_price=row.bundlePrice;item.bundle_gift_enabled=row.bundleGiftEnabled;item.bundle_gift_text=row.bundleGiftText;}});
            body.order.bundle_attribution=captureAttribution();
            opts={...opts,body:JSON.stringify(body)};
          }catch(err){console.warn("Bundle checkout metadata could not be attached",err)}
        }
        const response=await oldFetch(url,opts);
        if(String(url).includes("place-cod-order")&&response.ok&&cart.some(r=>r.bundleGroupId)){const first=cart.find(r=>r.bundleGroupId);track("bundle_checkout_completed",{offer_id:first.bundleOfferId,quantity:first.bundleQuantity,price:first.bundlePrice});track("bundle_order_confirmed",{offer_id:first.bundleOfferId,quantity:first.bundleQuantity,price:first.bundlePrice});}
        return response;
      };
      try{return await originalSubmit(e)}finally{window.fetch=oldFetch}
    };
  }
  window.renderTattooouiBundle = renderBundle;\n  function ensureBundlePathRoute(){if(location.pathname==="/bundle"&&!location.hash.startsWith("#/bundle")){const params=new URLSearchParams(location.search);location.hash="/bundle"+(params.toString()?"?"+params.toString():"");}}
  loadState();captureAttribution();
  window.addEventListener("pagehide",()=>{const current=offer(state.offerId);if(state.step==="select"&&state.selected.length&&!state.completedAt)trackOnce("bundle_abandoned",{offer_id:state.offerId,quantity:current?.quantity,price:current?.price,selected_count:state.selected.length});});
  loadConfig().then(()=>{
    ensureBundlePathRoute();
    // Campaign deep links: #/bundle?offer=5 should open the chosen offer's tattoo selector.
    const routeParams = new URLSearchParams(location.hash.split("?")[1] || location.search || "");
    const campaignOffer = routeParams.get("offer");
    if (campaignOffer && offer(campaignOffer)) {
      state.offerId = String(offer(campaignOffer).id);
      state.step = "select";
      state.selected = [];
      state.query = "";
      state.category = "all";
      state.completedAt = null;
      state.upgradeDeclined = null;
      saveState();
    }
    if(state.offerId&&!offer(state.offerId)){state.offerId=null;state.selected=[];state.step="offers";saveState()}
    patchRender();patchCart();
    if(location.hash.startsWith("#/bundle"))renderBundle();
    window.addEventListener("hashchange",()=>{if(location.hash.startsWith("#/bundle"))renderBundle()});
  });
})();
