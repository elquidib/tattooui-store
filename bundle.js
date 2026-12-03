(function(){
  const STORAGE_KEY = "tattooui-bundle-draft-v2";
  const SESSION_KEY = "tattooui-bundle-session-v2";
  const $ = (id) => document.getElementById(id);
  let offers = [];
  let eligibleIds = null;
  let eligibleProducts = [];
  let promoSettings = null;
  let activeFilter = "الكل";
  let search = "";
  let currentStep = "offers";
  let draft = readDraft();

  function readDraft(){
    try { return JSON.parse(localStorage.getItem(STORAGE_KEY) || "null"); } catch { return null; }
  }
  function sessionId(){
    let id = sessionStorage.getItem(SESSION_KEY);
    if(!id){ id = (crypto.randomUUID ? crypto.randomUUID() : "bndl-"+Date.now()+"-"+Math.random().toString(36).slice(2)); sessionStorage.setItem(SESSION_KEY,id); }
    return id;
  }
  function captureUtm(){
    const params = new URLSearchParams(location.search);
    const keys = ["utm_source","utm_medium","utm_campaign","utm_content","utm_term"];
    const found = {};
    keys.forEach(k => { const v=params.get(k); if(v) found[k]=v.slice(0,200); });
    return found;
  }
  function persist(){
    if(!draft)return;
    draft.session_id = draft.session_id || sessionId();
    draft.updated_at = Date.now();
    localStorage.setItem(STORAGE_KEY,JSON.stringify(draft));
  }
  function money(v){ return Number(v||0).toLocaleString("fr-MA")+" DH"; }
  function esc(v){ return typeof window.esc==="function" ? window.esc(v) : String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c])); }
  async function track(eventName,metadata={}){
    try{
      const offer=selectedOffer()||draft?.offer_snapshot;
      const utm=draft?.utm||captureUtm();
      const config=typeof TATTOOUI_SUPABASE!=="undefined"?TATTOOUI_SUPABASE:null;
      if(!config?.url||!config?.publishableKey)return;
      await fetch(config.url+"/functions/v1/track-bundle-event",{
        method:"POST",headers:{"Content-Type":"application/json",apikey:config.publishableKey,Authorization:"Bearer "+config.publishableKey},
        body:JSON.stringify({event_name:eventName,offer_id:offer?.id||null,session_id:draft?.session_id||sessionId(),metadata,utm_source:utm.utm_source,utm_medium:utm.utm_medium,utm_campaign:utm.utm_campaign,utm_content:utm.utm_content,utm_term:utm.utm_term})
      });
    }catch(error){console.debug("Bundle analytics skipped",error)}
  }
  function activeOffer(o){
    const now=Date.now();
    return o.enabled && (!o.starts_at || new Date(o.starts_at).getTime()<=now) && (!o.ends_at || new Date(o.ends_at).getTime()>now);
  }
  async function load(){
    if(typeof window.supabaseRest!=="function") throw new Error("Store connection is not ready.");
    const [rawOffers, rawEligible, rawSettings] = await Promise.all([
      window.supabaseRest("bundle_offers?select=id,offer_key,name,description,tattoo_quantity,bundle_price,badge,is_featured,enabled,all_active_products,gift_enabled,gift_type,gift_product_id,gift_name,gift_message,starts_at,ends_at,sort_order&enabled=eq.true&order=sort_order.asc"),
      window.supabaseRest("bundle_offer_products?select=offer_id,product_id"),
      window.supabaseRest("bundle_settings?select=upgrade_enabled,popup_enabled,popup_delay_seconds,popup_cooldown_days,popup_title,popup_message,homepage_banner_enabled,homepage_banner_text&id=eq.true&limit=1")
    ]);
    promoSettings=rawSettings?.[0]||promoSettings;
    eligibleProducts=Array.isArray(rawEligible)?rawEligible:[];
    offers=(Array.isArray(rawOffers)?rawOffers:[]).filter(activeOffer);
    const direct = new URLSearchParams(location.search).get("offer");
    if(direct){
      const match=offers.find(o=>o.offer_key===direct || String(o.tattoo_quantity)===direct || o.id===direct);
      if(match && (!draft || draft.offer_key!==match.offer_key)){
        draft={offer_key:match.offer_key,offer_snapshot:match,selected_ids:[],step:"select",session_id:sessionId(),utm:captureUtm()};
      }
    }
    if(draft?.offer_key && !offers.some(o=>o.offer_key===draft.offer_key)) draft=null;
    if(draft?.offer_key){
      const o=offers.find(x=>x.offer_key===draft.offer_key);
      eligibleIds=o?.all_active_products ? null : new Set(eligibleProducts.filter(x=>x.offer_id===o.id).map(x=>x.product_id));
    }else eligibleIds=null;
    if(draft?.step)currentStep=draft.step;
    if(draft)persist();
    if(!sessionStorage.getItem("tattooui-bundle-landing-viewed")){sessionStorage.setItem("tattooui-bundle-landing-viewed","1");track("landing_view",{step:"landing"})}
    if(draft?.offer_key)track("offer_view",{tattoo_quantity:draft.offer_snapshot?.tattoo_quantity});
  }
  function selectedOffer(){return offers.find(o=>o.offer_key===draft?.offer_key)||null;}
  function availableProducts(){
    const list=Array.isArray(products)?products:[];
    return list.filter(p=>p && p.dbId && p.status!=="draft" && Number(p.stock??1)>0 && (!eligibleIds || eligibleIds.has(p.dbId)));
  }
  function categories(){
    return ["الكل",...new Set(availableProducts().map(p=>p.cat).filter(Boolean))];
  }
  function selectedProducts(){
    const ids=new Set(draft?.selected_ids||[]);
    return availableProducts().filter(p=>ids.has(p.dbId));
  }
  function render(){
    const app=$("app"); if(!app)return;
    app.innerHTML='<div class="bundle-shell" dir="rtl" lang="ar"><header class="bundle-head"><a href="/" class="bundle-brand">TATTO<span>✦</span>OUI</a><a class="bundle-back" href="/" onclick="event.preventDefault();location.href=\'/\'">رجوع للموقع</a></header><div id="bundle-content" class="bundle-content"><div class="bundle-loading">كنوجدو ليك العروض...</div></div></div>';
    load().then(()=>{
      const p=window.syncStorefrontProductImages ? window.syncStorefrontProductImages() : Promise.resolve();
      return p;
    }).then(()=>{if(draft){const valid=new Set(availableProducts().map(p=>p.dbId));draft.selected_ids=(draft.selected_ids||[]).filter(id=>valid.has(id));persist()}draw()}).catch(err=>{
      console.error("Bundle load failed",err);
      const el=$("bundle-content"); if(el)el.innerHTML='<div class="bundle-empty"><h1>ما قدرناش نحملو العروض دابا</h1><p>تأكد من الاتصال وحاول مرة أخرى.</p><button class="bundle-btn" onclick="window.TATTOOUIBundle.render()">عاود المحاولة</button></div>';
    });
  }
  function draw(){
    const root=$("bundle-content"); if(!root)return;
    if(!offers.length){
      root.innerHTML='<section class="bundle-empty"><span class="bundle-kicker">TATTO✦OUI</span><h1>قريباً عروض Build Your Bundle</h1><p>العروض مازال ما تفعّلوش. رجع لينا قريب باش تختار التصاميم ديالك وتستافد من الباقة.</p><a class="bundle-btn" href="/">تصفح التاتو</a></section>';
      return;
    }
    if(!draft?.offer_key || currentStep==="offers") drawOffers(root);
    else if(currentStep==="review") drawReview(root);
    else drawSelector(root);
  }
  function drawOffers(root){
    root.innerHTML='<section class="bundle-intro"><span class="bundle-kicker">TATTO✦OUI · عرض خاص</span><h1>صايب الباقة ديالك</h1><p>اختار الباقة اللي تناسبك، ومن بعد اختار التصاميم اللي عجبوك.</p></section><section class="bundle-offers">'+offers.map(o=>'<article class="bundle-offer '+(o.is_featured?'featured':'')+'"><div class="bundle-offer-top">'+(o.badge?'<span class="bundle-badge">'+esc(o.badge)+'</span>':'')+'<span class="bundle-count">'+Number(o.tattoo_quantity)+' تاتو</span></div><h2>'+esc(o.name)+'</h2><p>'+esc(o.description||"اختار التصاميم المفضلة عندك")+'</p><div class="bundle-price">'+money(o.bundle_price)+'</div>'+(o.gift_enabled?'<div class="bundle-gift">🎁 '+esc(o.gift_message||"هدية مجانية مع الباقة ديالك")+'</div>':'')+'<button class="bundle-btn" onclick="window.TATTOOUIBundle.choose(\''+esc(o.offer_key)+'\')">اختار هاد الباقة</button></article>').join("")+'</section>';
  }
  function choose(key){
    const offer=offers.find(o=>o.offer_key===key); if(!offer)return;
    draft={offer_key:key,offer_snapshot:offer,selected_ids:[],step:"select",session_id:sessionId(),utm:{...captureUtm(),...(draft?.utm||{})}};
    eligibleIds=offer.all_active_products?null:new Set(eligibleProducts.filter(x=>x.offer_id===offer.id).map(x=>x.product_id));
    currentStep="select";activeFilter="الكل";search="";persist();track("offer_selected",{tattoo_quantity:offer.tattoo_quantity,bundle_price:offer.bundle_price});draw();
  }
  function drawSelector(root){
    const offer=selectedOffer(); if(!offer){draft=null;currentStep="offers";draw();return}
    const list=availableProducts(), chosen=new Set(draft.selected_ids||[]), count=chosen.size, needed=Number(offer.tattoo_quantity);
    const cats=categories();
    const visible=list.filter(p=>(activeFilter==="الكل"||p.cat===activeFilter)&&(!search||[p.name,p.cat,...(p.tags||[])].join(" ").toLowerCase().includes(search.toLowerCase())));
    root.innerHTML='<div class="bundle-progress-head"><button class="bundle-back" onclick="window.TATTOOUIBundle.backToOffers()">← الباقات</button><span class="bundle-kicker">المرحلة 1 من 2</span></div><section class="bundle-intro compact"><span class="bundle-kicker">'+esc(offer.name)+'</span><h1>اختار التاتو اللي عجبوك</h1><p>اختار '+needed+' تصاميم بالضبط، وتقدر تبدل اختيارك قبل ما تكمل.</p></section><div class="bundle-counter"><div><b>'+count+' / '+needed+'</b><span>'+(count===needed?"كملتي الباقة ديالك! 🎉":"باقي ليك "+(needed-count)+" باش تكمل الباقة")+'</span></div><strong>'+money(offer.bundle_price)+'</strong><div class="bundle-progress"><i style="width:'+Math.min(100,count/needed*100)+'%"></i></div></div><div class="bundle-tools"><input aria-label="بحث" placeholder="قلب على تاتو..." value="'+esc(search)+'" oninput="window.TATTOOUIBundle.search(this.value)"><div class="bundle-filters">'+cats.map(c=>'<button class="bundle-chip '+(c===activeFilter?'active':'')+'" onclick="window.TATTOOUIBundle.filter(\''+esc(c)+'\')">'+esc(c)+'</button>').join("")+'</div></div><div class="bundle-products">'+(visible.length?visible.map(p=>'<button class="bundle-product '+(chosen.has(p.dbId)?'selected':'')+'" onclick="window.TATTOOUIBundle.toggle(\''+p.dbId+'\')"><span class="bundle-product-image"><img src="'+esc(p.images?.[0]?.src||"")+'" alt="'+esc(p.name)+'" loading="lazy">'+(chosen.has(p.dbId)?'<i>✓</i>':'')+'</span><span class="bundle-product-name">'+esc(p.name)+'</span><small>'+money(p.price)+'</small></button>').join(""):'<div class="bundle-no-results">ما لقينا حتى تصميم بهاد البحث.</div>')+'</div><div class="bundle-sticky"><div><b>'+count+' / '+needed+'</b><span>'+money(offer.bundle_price)+'</span></div><button class="bundle-btn" '+(count!==needed?'disabled':'')+' onclick="window.TATTOOUIBundle.review()">كمّل الطلب ديالك</button></div>';
  }
  function toggle(id){
    const offer=selectedOffer(); if(!offer)return;
    const chosen=new Set(draft.selected_ids||[]);
    if(chosen.has(id))chosen.delete(id);
    else if(chosen.size<Number(offer.tattoo_quantity))chosen.add(id);
    else {if(window.toast)window.toast("وصلتي للعدد المطلوب ديال التاتو");return}
    const scrollY=window.scrollY;draft.selected_ids=[...chosen];persist();track(chosen.has(id)?"product_selected":"product_removed",{product_id:id,selected_count:chosen.size,tattoo_quantity:offer.tattoo_quantity});draw();window.scrollTo(0,scrollY);
  }
  function drawReview(root){
    const offer=selectedOffer();const items=selectedProducts();
    const nextOffer=promoSettings?.upgrade_enabled===false?null:offers.filter(o=>Number(o.tattoo_quantity)>Number(offer.tattoo_quantity)).sort((a,b)=>Number(a.tattoo_quantity)-Number(b.tattoo_quantity))[0];
    const priceDiff=nextOffer?Number(nextOffer.bundle_price)-Number(offer.bundle_price):0;
    const upgradeMarkup=nextOffer&&priceDiff>0?'<div class="bundle-upgrade"><span class="bundle-kicker">ترقية اختيارية</span><b>زيد غير '+money(priceDiff)+' وخد '+(Number(nextOffer.tattoo_quantity)-Number(offer.tattoo_quantity))+' تاتو آخرين</b><button class="bundle-btn ghost" onclick="window.TATTOOUIBundle.upgrade(\''+esc(nextOffer.offer_key)+'\')">طوّر الباقة ديالك</button></div>':'';
    if(upgradeMarkup)track("upgrade_viewed",{tattoo_quantity:nextOffer.tattoo_quantity,bundle_price:nextOffer.bundle_price});
    root.innerHTML='<button class="bundle-back" onclick="window.TATTOOUIBundle.edit()">← رجع للاختيار</button><section class="bundle-intro compact"><span class="bundle-kicker">المرحلة 2 من 2</span><h1>الباقة ديالك واجدة 🎉</h1><p>راجع الاختيارات ديالك قبل ما تكمل الطلب.</p></section><div class="bundle-review"><div class="bundle-review-items">'+items.map(p=>'<div class="bundle-review-item"><img src="'+esc(p.images?.[0]?.src||"")+'" alt="'+esc(p.name)+'"><div><b>'+esc(p.name)+'</b><small>تاتو ضمن الباقة</small></div><button onclick="window.TATTOOUIBundle.remove(\''+p.dbId+'\')">حذف</button></div>').join("")+'</div><div class="bundle-review-total"><span>'+esc(offer.name)+' · '+items.length+' تاتو</span><strong>'+money(offer.bundle_price)+'</strong></div>'+(offer.gift_enabled?'<div class="bundle-gift">🎁 '+esc(offer.gift_message||"هدية مجانية مع الباقة ديالك")+'</div>':'')+upgradeMarkup+'<p class="bundle-shipping-note">التوصيل حسب شروط التوصيل المعمول بها فالموقع.</p><button class="bundle-btn wide" onclick="window.TATTOOUIBundle.checkout()">كمّل الشراء</button></div>';
  }
  function upgrade(key){
    const next=offers.find(o=>o.offer_key===key);if(!next||!draft)return;
    draft.offer_key=next.offer_key;draft.offer_snapshot=next;eligibleIds=next.all_active_products?null:new Set(eligibleProducts.filter(x=>x.offer_id===next.id).map(x=>x.product_id));const valid=new Set(availableProducts().map(p=>p.dbId));draft.selected_ids=(draft.selected_ids||[]).filter(id=>valid.has(id));draft.step="select";currentStep="select";persist();
    track("upgrade_accepted",{tattoo_quantity:next.tattoo_quantity,bundle_price:next.bundle_price,selected_count:draft.selected_ids.length});
    draw();
  }
  function review(){
    const offer=selectedOffer();if(!offer||draft.selected_ids.length!==Number(offer.tattoo_quantity))return;
    currentStep="review";draft.step="review";persist();track("selection_completed",{tattoo_quantity:offer.tattoo_quantity,selected_count:draft.selected_ids.length,bundle_price:offer.bundle_price});if(offer.gift_enabled)track("gift_view",{tattoo_quantity:offer.tattoo_quantity});draw();
  }
  function edit(){currentStep="select";draft.step="select";persist();draw()}
  function remove(id){draft.selected_ids=(draft.selected_ids||[]).filter(x=>x!==id);currentStep="select";draft.step="select";persist();draw()}
  function backToOffers(){draft=null;eligibleIds=null;currentStep="offers";localStorage.removeItem(STORAGE_KEY);draw()}
  function checkout(){
    const offer=selectedOffer();const items=selectedProducts();
    if(!offer||items.length!==Number(offer.tattoo_quantity)){currentStep="select";draw();return}
    if(!Array.isArray(cart))return;
    cart=items.map(p=>({id:p.id,qty:1}));
    if(typeof window.saveCart==="function")window.saveCart();
    draft.step="checkout";persist();track("checkout_started",{tattoo_quantity:offer.tattoo_quantity,bundle_price:offer.bundle_price});
    history.pushState({bundle:true}, "", "/#/checkout");
    if(typeof window.render==="function")window.render();
    window.scrollTo({top:0,behavior:"instant"});
    setTimeout(()=>window.renderTurnstile?.(),150);
  }
  function searchFor(value){search=value||"";draw();const input=document.querySelector("#bundle-content .bundle-tools input");if(input){input.focus();input.setSelectionRange(search.length,search.length)}}
  function filterBy(value){activeFilter=value;draw()}
  async function maybePopup(path){
    if(path!=="/" || location.pathname.replace(/\/+$/,"")==="/bundle" || location.hash==="#/checkout")return;
    if(sessionStorage.getItem("tattooui-bundle-popup-shown"))return;
    try{
      if(!promoSettings){
        const rows=await window.supabaseRest("bundle_settings?select=popup_enabled,popup_delay_seconds,popup_cooldown_days,popup_title,popup_message,homepage_banner_enabled,homepage_banner_text&id=eq.true&limit=1");
        promoSettings=rows?.[0]||null;
      }
      if(!promoSettings)return;
      const active=await window.supabaseRest("bundle_offers?select=offer_key,is_featured&enabled=eq.true&order=sort_order.asc");
      if(!Array.isArray(active)||!active.length)return;
      const offer=active.find(x=>x.is_featured)||active[0];
      if(promoSettings.homepage_banner_enabled && promoSettings.homepage_banner_text && !document.getElementById("bundleHomepageBanner")){
        const banner=document.createElement("div");banner.id="bundleHomepageBanner";banner.className="bundle-home-banner";
        banner.innerHTML='<span>'+esc(promoSettings.homepage_banner_text)+'</span><a href="/bundle?offer='+encodeURIComponent(offer.offer_key)+'">اختار الباقة ←</a>';
        const app=document.getElementById("app");const topbar=app?.querySelector(".topbar");if(topbar)topbar.insertAdjacentElement("beforebegin",banner);else app?.prepend(banner);
      }
      if(!promoSettings.popup_enabled || sessionStorage.getItem("tattooui-bundle-popup-shown"))return;
      const cooldown=Math.max(1,Number(promoSettings.popup_cooldown_days)||7)*86400000;
      const dismissed=Number(localStorage.getItem("tattooui-bundle-popup-dismissed-at")||0);
      if(dismissed && Date.now()-dismissed<cooldown)return;
      sessionStorage.setItem("tattooui-bundle-popup-shown","1");
      setTimeout(()=>{
        const current=location.hash.replace(/^#/,"")||"/";
        if(current!=="/" || document.getElementById("bundlePromoOverlay"))return;
        const overlay=document.createElement("div");
        overlay.id="bundlePromoOverlay";overlay.className="bundle-promo-overlay";
        overlay.innerHTML='<div class="bundle-promo-dialog" role="dialog" aria-modal="true" aria-labelledby="bundlePromoTitle"><button class="bundle-promo-close" type="button" aria-label="إغلاق" onclick="window.TATTOOUIBundle.dismissPopup()">×</button><span class="bundle-kicker">TATTO✦OUI</span><h2 id="bundlePromoTitle">'+esc(promoSettings.popup_title||"عرض خاص من Tattooui")+'</h2><p>'+esc(promoSettings.popup_message||"اختار الباقة ديالك، واختار التاتو اللي عجبوك.")+'</p><a class="bundle-btn" href="/bundle?offer='+encodeURIComponent(offer.offer_key)+'">شوف الباقات</a></div>';
        overlay.addEventListener("click",e=>{if(e.target===overlay)dismissPopup()});
        document.body.appendChild(overlay);
      },Math.max(3,Math.min(120,Number(promoSettings.popup_delay_seconds)||8))*1000);
    }catch(error){console.debug("Bundle popup unavailable",error)}
  }
  function dismissPopup(){
    localStorage.setItem("tattooui-bundle-popup-dismissed-at",String(Date.now()));
    document.getElementById("bundlePromoOverlay")?.remove();
  }
  function getCheckoutDraft(){
    if(!draft || draft.step!=="checkout")return null;
    const offer=selectedOffer()||draft.offer_snapshot;if(!offer)return null;
    return {
      offer_key:offer.offer_key,
      offer_id:offer.id,
      product_ids:[...(draft.selected_ids||[])],
      tattoo_quantity:Number(offer.tattoo_quantity),
      bundle_price:Number(offer.bundle_price),
      gift_enabled:!!offer.gift_enabled,
      gift_message:offer.gift_message||"",
      session_id:draft.session_id||sessionId(),
      ...(draft.utm||{})
    };
  }
  function editFromCheckout(){if(!draft)return;draft.step="select";currentStep="select";persist();history.pushState({bundle:true},"","/bundle?offer="+encodeURIComponent(draft.offer_key)+"#/bundle");render();window.scrollTo({top:0,behavior:"instant"});}
  function complete(){localStorage.removeItem(STORAGE_KEY);draft=null;currentStep="offers";}
  window.TATTOOUIBundle={
    render,choose,toggle,review,edit,remove,backToOffers,checkout,search:searchFor,filter:filterBy,
    getCheckoutDraft,complete,refresh:draw,maybePopup,dismissPopup,editFromCheckout,upgrade
  };
  const style=document.createElement("style");
  style.textContent=`
  .bundle-home-banner{background:#111;color:#fff;display:flex;justify-content:center;align-items:center;gap:18px;padding:10px 16px;text-align:center;font-size:12px;font-weight:700;letter-spacing:.02em}.bundle-home-banner a{color:#fff;text-decoration:underline;text-underline-offset:3px;white-space:nowrap}\n  .bundle-promo-overlay{position:fixed;inset:0;z-index:9999;background:#0009;display:grid;place-items:center;padding:20px}.bundle-promo-dialog{position:relative;width:min(460px,100%);background:#f5f3ee;border-radius:18px;padding:34px 28px;text-align:center;box-shadow:0 25px 80px #0005}.bundle-promo-dialog h2{font:600 34px/1.05 "Playfair Display",serif;margin:14px 0}.bundle-promo-dialog p{color:#716f69;line-height:1.7;margin:0 0 22px}.bundle-promo-dialog .bundle-btn{display:inline-flex;align-items:center;justify-content:center}.bundle-promo-close{position:absolute;top:10px;left:12px;border:0;background:transparent;font-size:28px;color:#555;cursor:pointer}\n  .bundle-shell{min-height:100vh;background:#f5f3ee;color:#111;padding-bottom:100px;font-family:"DM Sans",system-ui,sans-serif}
  .bundle-head{height:68px;display:flex;align-items:center;justify-content:space-between;padding:0 22px;border-bottom:1px solid #ddd8cf;max-width:1240px;margin:auto}
  .bundle-brand{font:700 22px "Playfair Display",serif;letter-spacing:.12em}.bundle-brand span{font:14px Arial;color:#8a7a5e}
  .bundle-back{border:0;background:none;color:#625e57;font-size:13px;font-weight:700;cursor:pointer;padding:10px}
  .bundle-content{max-width:1120px;margin:auto;padding:42px 22px}
  .bundle-intro{text-align:center;max-width:700px;margin:12px auto 34px}.bundle-intro.compact{margin-bottom:20px}
  .bundle-kicker{font-size:10px;letter-spacing:.18em;text-transform:uppercase;color:#817b71;font-weight:800}
  .bundle-intro h1{font:600 clamp(34px,6vw,58px)/1.05 "Playfair Display",serif;margin:13px 0}
  .bundle-intro p{color:#716f69;line-height:1.7;margin:0 auto;max-width:550px}
  .bundle-offers{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:16px}
  .bundle-offer{background:#fff;border:1px solid #e0dbd2;border-radius:18px;padding:24px;display:flex;flex-direction:column;min-height:300px}
  .bundle-offer.featured{border:2px solid #171717;box-shadow:0 15px 35px #0000000c;transform:translateY(-5px)}
  .bundle-offer-top{display:flex;justify-content:space-between;align-items:center;gap:8px}.bundle-badge{font-size:9px;text-transform:uppercase;letter-spacing:.1em;background:#111;color:white;padding:7px 9px;border-radius:99px}
  .bundle-count{font-size:12px;font-weight:800;color:#777}.bundle-offer h2{font:600 28px "Playfair Display",serif;margin:22px 0 8px}
  .bundle-offer p{color:#777;line-height:1.6;font-size:13px;flex:1}.bundle-price{font-size:30px;font-weight:800;margin:16px 0}
  .bundle-gift{background:#f6f1e8;border-radius:10px;padding:12px;font-size:12px;font-weight:700;margin:10px 0 14px}
  .bundle-btn{border:0;border-radius:10px;background:#111;color:#fff;padding:15px 20px;font-weight:800;min-height:50px;cursor:pointer}.bundle-btn:disabled{opacity:.35;cursor:not-allowed}.bundle-btn.wide{width:100%}
  .bundle-progress-head{display:flex;align-items:center;justify-content:space-between}.bundle-counter{position:sticky;top:8px;z-index:10;background:#fff;border:1px solid #e0dbd2;border-radius:14px;padding:14px 16px;margin:18px 0 20px;box-shadow:0 8px 25px #0000000b}
  .bundle-counter>div:first-child{display:flex;align-items:center;gap:12px}.bundle-counter b{font-size:18px}.bundle-counter span{font-size:12px;color:#777}.bundle-counter>strong{float:left;margin-top:-22px;font-size:18px}
  .bundle-progress{height:5px;background:#e8e4dc;border-radius:9px;margin-top:12px;overflow:hidden}.bundle-progress i{display:block;height:100%;background:#111;transition:width .2s}
  .bundle-tools{display:flex;flex-direction:column;gap:12px;margin-bottom:16px}.bundle-tools input{width:100%;max-width:420px;padding:13px 15px;border:1px solid #ddd8cf;border-radius:10px;background:#fff}
  .bundle-filters{display:flex;gap:7px;overflow:auto;padding-bottom:6px}.bundle-chip{white-space:nowrap;border:1px solid #ddd8cf;background:transparent;border-radius:99px;padding:9px 13px;font-size:11px;font-weight:700}.bundle-chip.active{background:#111;color:#fff;border-color:#111}
  .bundle-products{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:14px}.bundle-product{border:1px solid #e0dbd2;border-radius:12px;background:#fff;text-align:right;padding:9px;min-width:0;position:relative}.bundle-product.selected{border:2px solid #111;padding:8px;background:#f9f7f2}.bundle-product-image{display:block;position:relative;aspect-ratio:1;background:#f0ede7;border-radius:8px;overflow:hidden}.bundle-product-image img{width:100%;height:100%;object-fit:cover}.bundle-product-image i{position:absolute;top:8px;left:8px;width:26px;height:26px;border-radius:50%;background:#111;color:#fff;font-style:normal;display:grid;place-items:center;font-weight:900}
  .bundle-product-name{display:block;font-size:12px;font-weight:800;line-height:1.35;margin:10px 0 5px;min-height:32px}.bundle-product small{color:#777;font-size:11px}
  .bundle-sticky{position:fixed;bottom:0;left:0;right:0;z-index:30;background:#fff;border-top:1px solid #ddd8cf;padding:12px max(16px,env(safe-area-inset-right)) calc(12px + env(safe-area-inset-bottom)) max(16px,env(safe-area-inset-left));display:flex;align-items:center;justify-content:space-between;gap:12px;box-shadow:0 -8px 24px #0000000c}
  .bundle-sticky>div{display:flex;flex-direction:column;gap:3px}.bundle-sticky b{font-size:15px}.bundle-sticky span{font-size:11px;color:#777}
  .bundle-checkout .checkout-qty,.bundle-checkout .checkout-remove,.bundle-checkout .checkout-item-price b{display:none!important}.bundle-checkout .checkout-item-meta{font-weight:700;color:#6b6257}.bundle-checkout-banner{background:#f6f1e8;border:1px solid #e8dfd0;border-radius:12px;padding:13px 16px;margin:16px 0;font-weight:700;line-height:1.7}\n  .bundle-upgrade{display:flex;flex-direction:column;gap:9px;padding:16px;margin:14px 0;background:#f7f5ef;border:1px solid #e7e1d6;border-radius:12px}.bundle-upgrade b{font-size:14px;line-height:1.5}.bundle-btn.ghost{background:#fff;color:#111;border:1px solid #111}\n  .bundle-review{max-width:680px;margin:auto;background:#fff;border:1px solid #e0dbd2;border-radius:16px;padding:20px}.bundle-review-item{display:flex;align-items:center;gap:12px;padding:10px 0;border-bottom:1px solid #eee}.bundle-review-item img{width:58px;height:58px;object-fit:cover;border-radius:8px}.bundle-review-item div{flex:1}.bundle-review-item small{display:block;color:#777;margin-top:4px}.bundle-review-item button{border:0;background:none;color:#8c3933;font-size:12px}
  .bundle-review-total{display:flex;justify-content:space-between;align-items:center;padding:18px 0;font-size:14px}.bundle-review-total strong{font-size:22px}.bundle-shipping-note{font-size:12px;color:#777}
  .bundle-empty{text-align:center;max-width:600px;margin:12vh auto;padding:20px}.bundle-empty h1{font:600 38px "Playfair Display",serif}.bundle-empty p{color:#777;line-height:1.7}.bundle-loading,.bundle-no-results{text-align:center;padding:55px;color:#777}
  @media(max-width:800px){.bundle-content{padding:24px 14px}.bundle-offers{grid-template-columns:1fr}.bundle-offer{min-height:0;padding:20px}.bundle-offer.featured{transform:none;order:-1}.bundle-products{grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.bundle-intro h1{font-size:38px}.bundle-sticky .bundle-btn{min-width:54%;padding:13px 12px;font-size:12px}}
  @media(min-width:520px) and (max-width:800px){.bundle-products{grid-template-columns:repeat(3,minmax(0,1fr))}}
  @media(prefers-reduced-motion:reduce){.bundle-progress i{transition:none}}
  `;
  document.head.appendChild(style);
})();