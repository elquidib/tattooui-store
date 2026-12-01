(() => {
  const form=document.getElementById("settingsForm");
  if(!form||document.getElementById("bundleSystemAdminCard"))return;
  const defaults=[
    {id:"3",quantity:3,price:139,enabled:true,name:"3 تاتو",description:"اختار 3 تصاميم على ذوقك",badge:"",popular:false,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}},
    {id:"5",quantity:5,price:159,enabled:true,name:"5 تاتو",description:"اختار 5 تصاميم على ذوقك",badge:"الأكثر طلباً · أفضل قيمة",popular:true,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}},
    {id:"7",quantity:7,price:199,enabled:true,name:"7 تاتو",description:"اختار 7 تصاميم على ذوقك",badge:"",popular:false,gift:{enabled:true,type:"surprise",text:"هدية مفاجأة مجانية"}}
  ];
  const card=document.createElement("section");card.className="card";card.id="bundleSystemAdminCard";card.style.margin="14px 0";
  card.innerHTML='<h2>Build Your Bundle — عروض الباقات</h2><p class="muted">Manage the new multi-design bundle offers. This is separate from the existing Buy 2 Get 1 offer.</p><div id="bundleSystemOfferRows"></div><div class="card" style="background:#faf9f6;margin-top:14px"><h3>Promotional popup</h3><label style="display:flex;gap:8px;align-items:center"><input id="bundlePopupEnabled" type="checkbox" style="width:auto"> Enable popup on normal storefront visits</label><label>Popup delay (milliseconds)</label><input id="bundlePopupDelay" type="number" min="1000" step="1000" value="7000"><p class="hint">Popup is suppressed on checkout and while customers are in the bundle builder. Dismissal is remembered for the browsing session.</p></div><button type="button" id="saveBundleSystemConfig">Save bundle settings</button><p id="bundleSystemMessage" class="hint"></p>';
  const legacy=document.getElementById("bundleOfferAdminCard");if(legacy)legacy.insertAdjacentElement("afterend",card);else form.parentNode.insertBefore(card,form);
  function renderRows(offers){
    const rows=document.getElementById("bundleSystemOfferRows");
    rows.innerHTML=offers.map((o,i)=>'<div class="card" style="margin:10px 0;background:#fff"><div style="display:flex;justify-content:space-between;gap:8px;align-items:center"><b>Offer '+(i+1)+'</b><label style="display:flex;gap:7px;align-items:center;margin:0"><input type="checkbox" data-enabled="'+i+'" '+(o.enabled?'checked':'')+' style="width:auto"> Enabled</label></div><div class="formgrid"><div><label>Tattoos quantity</label><input data-quantity="'+i+'" type="number" min="1" max="20" value="'+Number(o.quantity||0)+'"></div><div><label>Price (DH)</label><input data-price="'+i+'" type="number" min="1" step="1" value="'+Number(o.price||0)+'"></div></div><label>Offer name (customer display)</label><input data-name="'+i+'" value="'+esc(o.name||'')+'"><label>Description</label><input data-description="'+i+'" value="'+esc(o.description||'')+'"><label>Badge</label><input data-badge="'+i+'" value="'+esc(o.badge||'')+'"><label style="display:flex;gap:8px;align-items:center"><input type="checkbox" data-popular="'+i+'" '+(o.popular?'checked':'')+' style="width:auto"> Mark as Most Popular</label><label style="display:flex;gap:8px;align-items:center"><input type="checkbox" data-gift="'+i+'" '+(o.gift?.enabled?'checked':'')+' style="width:auto"> Include free gift</label><label>Gift message</label><input data-gift-text="'+i+'" value="'+esc(o.gift?.text||'هدية مفاجأة مجانية')+'"></div>').join("");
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
      document.getElementById("bundlePopupDelay").value=Number(popup.delay||7000);
    }catch(e){document.getElementById("bundleSystemMessage").textContent="Could not load: "+e.message;renderRows(offers)}
  }
  function read(){
    return offers.map((o,i)=>({...o,id:String(o.id||o.quantity||i),quantity:Math.max(1,Number(document.querySelector('[data-quantity="'+i+'"]').value||1)),price:Math.max(1,Number(document.querySelector('[data-price="'+i+'"]').value||1)),enabled:document.querySelector('[data-enabled="'+i+'"]').checked,name:document.querySelector('[data-name="'+i+'"]').value.trim(),description:document.querySelector('[data-description="'+i+'"]').value.trim(),badge:document.querySelector('[data-badge="'+i+'"]').value.trim(),popular:document.querySelector('[data-popular="'+i+'"]').checked,gift:{enabled:document.querySelector('[data-gift="'+i+'"]').checked,type:"surprise",text:document.querySelector('[data-gift-text="'+i+'"]').value.trim()||"هدية مفاجأة مجانية"}}));
  }
  document.getElementById("saveBundleSystemConfig").onclick=async()=>{
    const btn=document.getElementById("saveBundleSystemConfig"),msg=document.getElementById("bundleSystemMessage");btn.disabled=true;btn.textContent="Saving…";
    try{
      const next=read();if(next.filter(o=>o.enabled).length===0)throw new Error("At least one offer must be enabled.");
      if(next.some(o=>!o.name||!Number.isFinite(o.quantity)||o.quantity<1||o.quantity>20||!Number.isFinite(o.price)||o.price<=0))throw new Error("Check each enabled offer's name, quantity and price.");
      if(next.filter(o=>o.popular).length>1)throw new Error("Only one offer can be marked Most Popular.");
      const config={offers:next,popup:{enabled:document.getElementById("bundlePopupEnabled").checked,delay:Math.max(1000,Number(document.getElementById("bundlePopupDelay").value||7000)),frequency:"session"}};
      const {error}=await db.from("site_settings").update({bundle_system_config:config}).eq("id",true);if(error)throw error;
      offers=next;popup=config.popup;msg.textContent="Saved ✓";msg.className="success";
    }catch(e){msg.textContent=e.message;msg.className="error"}finally{btn.disabled=false;btn.textContent="Save bundle settings"}
  };
  load();
})();
