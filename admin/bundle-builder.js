(() => {
  const form=document.getElementById("settingsForm");
  if(!form||document.getElementById("bundleSystemAdminCard"))return;
  const defaults=[
    {id:"3",quantity:3,price:139,enabled:true,name:"3 تاتو",description:"اختار 3 تصاميم على ذوقك",badge:"",popular:false,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}},
    {id:"5",quantity:5,price:159,enabled:true,name:"5 تاتو",description:"اختار 5 تصاميم على ذوقك",badge:"الأكثر طلباً · أفضل قيمة",popular:true,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}},
    {id:"7",quantity:7,price:199,enabled:true,name:"7 تاتو",description:"اختار 7 تصاميم على ذوقك",badge:"",popular:false,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}}
  ];
  const card=document.createElement("section");card.className="card";card.id="bundleSystemAdminCard";card.style.margin="14px 0";
  card.innerHTML='<h2>Build Your Bundle — عروض الباقات</h2><p class="muted">Manage the new multi-design bundle offers. This is separate from the existing Buy 2 Get 1 offer.</p><div id="bundleSystemOfferRows"></div><button type="button" id="addBundleOffer">Add offer</button><div class="card" style="background:#faf9f6;margin-top:14px"><h3>Promotional popup</h3><label style="display:flex;gap:8px;align-items:center"><input id="bundlePopupEnabled" type="checkbox" style="width:auto"> Enable popup on normal storefront visits</label><label>Popup delay (milliseconds)</label><input id="bundlePopupDelay" type="number" min="1000" step="1000" value="7000"><label>Popup frequency</label><select id="bundlePopupFrequency"><option value="session">Once per session</option><option value="visitor">Once per visitor (persistent)</option></select><p class="hint">Popup is suppressed on checkout and while customers are in the bundle builder. Dismissal follows the selected frequency (session or persistent visitor).</p></div><button type="button" id="saveBundleSystemConfig">Save bundle settings</button><p id="bundleSystemMessage" class="hint"></p>';
  const analytics=document.createElement("div");analytics.className="card";analytics.style.margin="14px 0";analytics.innerHTML='<h3>Bundle funnel analytics · Last 30 days</h3><button type="button" id="refreshBundleAnalytics">Refresh</button><div id="bundleAnalyticsMetrics" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:8px;margin:12px 0"></div><div id="bundleAnalyticsBreakdown"></div><p id="bundleAnalyticsMessage" class="hint"></p>';card.appendChild(analytics);
  async function refreshAnalytics(){
    const host=document.getElementById("bundleAnalyticsMetrics"),breakdown=document.getElementById("bundleAnalyticsBreakdown"),msg=document.getElementById("bundleAnalyticsMessage");
    msg.textContent="Loading analytics…";
    try{
      const since=new Date(Date.now()-30*86400000).toISOString();
      const {data,error}=await db.from("bundle_events").select("event_name,offer_id,quantity,price,session_id,product_id,campaign_source,campaign_medium,campaign_name,created_at").gte("created_at",since).order("created_at",{ascending:false}).limit(5000);
      if(error)throw error;
      const rows=data||[],count=name=>rows.filter(r=>r.event_name===name).length;
      const revenue=rows.filter(r=>r.event_name==="bundle_order_confirmed").reduce((sum,r)=>sum+Number(r.price||0),0);const metrics=[["Landing visits",count("bundle_landing_view")],["Offer selections",count("bundle_offer_selected")],["Completed selections",count("bundle_selection_completed")],["Checkout starts",count("bundle_checkout_started")],["Confirmed orders",count("bundle_order_confirmed")],["Bundle revenue",num(revenue)+" DH"],["Checkout conversion",count("bundle_order_confirmed")+"/"+Math.max(count("bundle_checkout_started"),1)]];
      host.innerHTML=metrics.map(([label,value])=>'<div style="background:#faf9f6;border:1px solid #e5e1d9;border-radius:12px;padding:12px"><small style="display:block;color:#777">'+label+'</small><b style="font-size:20px">'+value+'</b></div>').join("");
      const offerMap={};rows.forEach(r=>{const key=r.offer_id||"unknown";offerMap[key]=offerMap[key]||{};offerMap[key][r.event_name]=(offerMap[key][r.event_name]||0)+1});
      const sourceMap={};rows.forEach(r=>{const key=(r.campaign_source||"direct")+"/"+(r.campaign_medium||"");sourceMap[key]=(sourceMap[key]||0)+1});
      breakdown.innerHTML='<h4>By offer</h4><div style="overflow:auto"><table class="table"><thead><tr><th>Offer</th><th>Selections</th><th>Completed</th><th>Checkout</th><th>Orders</th></tr></thead><tbody>'+Object.keys(offerMap).map(id=>'<tr><td>'+esc(id)+'</td><td>'+Number(offerMap[id].bundle_offer_selected||0)+'</td><td>'+Number(offerMap[id].bundle_selection_completed||0)+'</td><td>'+Number(offerMap[id].bundle_checkout_started||0)+'</td><td>'+Number(offerMap[id].bundle_order_confirmed||0)+'</td></tr>').join("")+'</tbody></table></div><h4>Campaign/source</h4><ul>'+Object.entries(sourceMap).sort((a,b)=>b[1]-a[1]).map(([key,value])=>'<li>'+esc(key)+' — '+value+'</li>').join("")+'</ul>';
      msg.textContent="Actual events loaded: "+rows.length+(rows.length>=5000?" (limited to latest 5,000)":"");
    }catch(e){msg.textContent="Analytics unavailable: "+e.message}
  }
  document.getElementById("refreshBundleAnalytics").onclick=refreshAnalytics;
  const legacy=document.getElementById("bundleOfferAdminCard");if(legacy)legacy.insertAdjacentElement("afterend",card);else form.parentNode.insertBefore(card,form);
  refreshAnalytics();
  function renderRows(offers){
    const rows=document.getElementById("bundleSystemOfferRows");
    rows.innerHTML=offers.map((o,i)=>'<div class="card" style="margin:10px 0;background:#fff"><div style="display:flex;justify-content:space-between;gap:8px;align-items:center"><b>Offer '+(i+1)+'</b><button type="button" data-remove-offer="'+i+'" class="secondary">Remove</button><label style="display:flex;gap:7px;align-items:center;margin:0"><input type="checkbox" data-enabled="'+i+'" '+(o.enabled?'checked':'')+' style="width:auto"> Enabled</label></div><div class="formgrid"><div><label>Tattoos quantity</label><input data-quantity="'+i+'" type="number" min="1" max="20" value="'+Number(o.quantity||0)+'"></div><div><label>Price (DH)</label><input data-price="'+i+'" type="number" min="1" step="1" value="'+Number(o.price||0)+'"></div></div><label>Offer name (customer display)</label><input data-name="'+i+'" value="'+esc(o.name||'')+'"><label>Description</label><input data-description="'+i+'" value="'+esc(o.description||'')+'"><label>Badge</label><input data-badge="'+i+'" value="'+esc(o.badge||'')+'"><label style="display:flex;gap:8px;align-items:center"><input type="checkbox" data-popular="'+i+'" '+(o.popular?'checked':'')+' style="width:auto"> Mark as Most Popular</label><label style="display:flex;gap:8px;align-items:center"><input type="checkbox" data-gift="'+i+'" '+(o.gift?.enabled?'checked':'')+' style="width:auto"> Include free gift</label><label>Gift message</label><input data-gift-text="'+i+'" value="'+esc(o.gift?.text||'هدية مفاجأة مجانية')+'"></div>').join("")
    rows.querySelectorAll("[data-remove-offer]").forEach(btn=>btn.onclick=()=>{if(offers.length<=1)return;offers.splice(Number(btn.dataset.removeOffer),1);renderRows(offers)});
    rows.querySelectorAll("[data-remove-offer]").forEach(btn=>btn.onclick=()=>{const i=Number(btn.dataset.removeOffer);if(offers.length<=1){alert("Keep at least one offer.");return}offers.splice(i,1);renderRows(offers)});
  ;
  }
  let offers=defaults;
  let popup={enabled:false,delay:7000,frequency:"session"};
  async function load(){
    try{
      const {data,error}=await db.from("site_settings").select("bundle_system_config").eq("id",true).maybeSingle();
      if(error)throw error;
      const raw=data?.bundle_system_config;
      if(raw&&Array.isArray(raw.offers)&&raw.offers.length)offers=raw.offers;
      popup={...popup,...(raw?.popup||{})};renderRows(offers);
      document.getElementById("bundlePopupEnabled").checked=!!popup.enabled;
      document.getElementById("bundlePopupDelay").value=Number(popup.delay||7000);document.getElementById("bundlePopupFrequency").value=popup.frequency==="visitor"?"visitor":"session";
    }catch(e){document.getElementById("bundleSystemMessage").textContent="Could not load: "+e.message;renderRows(offers)}
  }
  function read(){
    return offers.map((o,i)=>({...o,id:String(o.id||o.quantity||i),quantity:Math.max(1,Number(document.querySelector('[data-quantity="'+i+'"]').value||1)),price:Math.max(1,Number(document.querySelector('[data-price="'+i+'"]').value||1)),enabled:document.querySelector('[data-enabled="'+i+'"]').checked,name:document.querySelector('[data-name="'+i+'"]').value.trim(),description:document.querySelector('[data-description="'+i+'"]').value.trim(),badge:document.querySelector('[data-badge="'+i+'"]').value.trim(),popular:document.querySelector('[data-popular="'+i+'"]').checked,gift:{enabled:document.querySelector('[data-gift="'+i+'"]').checked,type:"surprise",text:document.querySelector('[data-gift-text="'+i+'"]').value.trim()||"هدية مفاجأة مجانية"}}));
  }
  document.getElementById("addBundleOffer").onclick=()=>{offers.push({id:"bundle-"+Date.now(),quantity:9,price:249,enabled:true,name:"9 تاتو",description:"اختار تصاميمك المفضلة",badge:"",popular:false,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}});renderRows(offers)};
  document.getElementById("saveBundleSystemConfig").onclick=async()=>{
    const btn=document.getElementById("saveBundleSystemConfig"),msg=document.getElementById("bundleSystemMessage");btn.disabled=true;btn.textContent="Saving…";
    try{
      const next=read();if(next.filter(o=>o.enabled).length===0)throw new Error("At least one offer must be enabled.");
      if(next.some(o=>o.enabled&&(!o.name||!Number.isFinite(o.quantity)||o.quantity<1||o.quantity>20||!Number.isFinite(o.price)||o.price<=0)))throw new Error("Check enabled offers name, quantity and price.");
      if(new Set(next.map(o=>String(o.id))).size!==next.length)throw new Error("Offer IDs must be unique.");
      const activeQuantities=next.filter(o=>o.enabled).map(o=>Number(o.quantity));
      if(new Set(activeQuantities).size!==activeQuantities.length)throw new Error("Enabled offers must have unique tattoo quantities.");
      if(next.filter(o=>o.popular&&o.enabled).length>1)throw new Error("Only one enabled offer can be marked Most Popular.");
      const config={offers:next,popup:{enabled:document.getElementById("bundlePopupEnabled").checked,delay:Math.max(1000,Number(document.getElementById("bundlePopupDelay").value||7000)),frequency:document.getElementById("bundlePopupFrequency").value}};
      const {error}=await db.from("site_settings").update({bundle_system_config:config}).eq("id",true);if(error)throw error;
      offers=next;popup=config.popup;msg.textContent="Saved ✓";msg.className="success";
    }catch(e){msg.textContent=e.message;msg.className="error"}finally{btn.disabled=false;btn.textContent="Save bundle settings"}
  };
  load();
})();
