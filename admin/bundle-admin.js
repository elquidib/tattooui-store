(function(){
  let offers=[], links=[];
  const $=id=>document.getElementById(id);
  const money=v=>Number(v||0).toLocaleString('en-US',{maximumFractionDigits:2});
  function localDate(v){if(!v)return '';const d=new Date(v);return new Date(d.getTime()-d.getTimezoneOffset()*60000).toISOString().slice(0,16)}
  function toggleEligibility(){ $('bundleEligibilityBox').classList.toggle('hidden',$('bundleAllProducts').checked); }
  function toggleGift(){ $('bundleGiftFields').classList.toggle('hidden',!$('bundleGiftEnabled').checked); toggleGiftType(); }
  function toggleGiftType(){ const type=$('bundleGiftType').value;$('bundleGiftProductWrap').classList.toggle('hidden',type!=='specific_product');$('bundleGiftCollectionWrap').classList.toggle('hidden',type!=='gift_collection'); }
  function renderProducts(selected){
    const ids=new Set(selected||[]);
    $('bundleEligibleProducts').innerHTML=(products||[]).filter(p=>p.status==='active').map(p=>'<label class="collection-check"><input type="checkbox" value="'+p.id+'" '+(ids.has(p.id)?'checked':'')+'> <span>'+esc(p.name)+'</span></label>').join('');
    $('bundleGiftProduct').innerHTML='<option value="">Select a gift product</option>'+(products||[]).filter(p=>p.status==='active').map(p=>'<option value="'+p.id+'">'+esc(p.name)+' · '+money(p.price)+' DH · stock '+p.stock+'</option>').join('');
    $('bundleGiftCollection').innerHTML='<option value="">Select a gift collection</option>'+(collections||[]).filter(x=>x.status==='active').map(x=>'<option value="'+x.id+'">'+esc(x.name)+'</option>').join('');
  }
  function reset(){
    $('bundleEditorTitle').textContent='Add bundle offer';$('bundleOfferId').value='';$('bundleOfferKey').value='';$('bundleOfferName').value='';
    $('bundleOfferQty').value=5;$('bundleOfferPrice').value=159;$('bundleOfferBadge').value='';$('bundleOfferSort').value=offers.length+1;
    $('bundleOfferDescription').value='';$('bundleOfferEnabled').checked=false;$('bundleOfferFeatured').checked=false;$('bundleAllProducts').checked=true;
    $('bundleGiftEnabled').checked=false;$('bundleGiftType').value='surprise_tattoo';$('bundleGiftProduct').value='';$('bundleGiftCollection').value='';$('bundleGiftName').value='';
    $('bundleGiftMessage').value='هدية مجانية مع الباقة ديالك';$('bundleOfferStarts').value='';$('bundleOfferEnds').value='';
    $('bundleEditorMessage').textContent='';renderProducts([]);toggleEligibility();toggleGift();
  }
  async function load(){
    const [or,lr,sr,er]=await Promise.all([
      db.from('bundle_offers').select('*').order('sort_order',{ascending:true}),
      db.from('bundle_offer_products').select('*'),
      db.from('bundle_settings').select('*').eq('id',true).maybeSingle(),
      db.from('bundle_events').select('event_name,offer_id,session_id,created_at,metadata,utm_source').order('created_at',{ascending:false}).limit(1000)
    ]);
    if(or.error){$('bundleListMessage').textContent=or.error.message;return}
    offers=or.data||[];links=lr.data||[];
    $('bundleOfferRows').innerHTML=offers.length?offers.map(o=>'<tr><td><b>'+esc(o.name)+'</b><div class="muted">'+esc(o.offer_key)+'</div></td><td>'+o.tattoo_quantity+'</td><td>'+money(o.bundle_price)+' DH</td><td>'+(o.gift_enabled?'Yes':'No')+'</td><td><span class="badge">'+(o.enabled?'Active':'Disabled')+'</span></td><td><button type="button" class="secondary" onclick="editBundleOffer(\''+o.id+'\')">Edit</button></td></tr>').join(''):'<tr><td colspan="6">No offers yet.</td></tr>';
    if(lr.error)$('bundleListMessage').textContent=lr.error.message;
    const s=sr.data||{};
    $('bundlePopupEnabled').checked=!!s.popup_enabled;$('bundlePopupDelay').value=s.popup_delay_seconds??8;
    $('bundlePopupCooldown').value=s.popup_cooldown_days??7;$('bundlePopupTitle').value=s.popup_title||'عرض خاص من Tattooui';
    $('bundlePopupMessage').value=s.popup_message||'';$('bundleBannerEnabled').checked=!!s.homepage_banner_enabled;
    $('bundleBannerText').value=s.homepage_banner_text||'';$('bundleUpgradeEnabled').checked=s.upgrade_enabled!==false;
    const events=er.data||[];
    const count=name=>events.filter(x=>x.event_name===name).length;
    const visits=new Set(events.filter(x=>x.event_name==='landing_view').map(x=>x.session_id)).size;
    $('bundleVisits').textContent=visits;
    $('bundleOfferPicks').textContent=count('offer_selected');
    $('bundleSelections').textContent=count('selection_completed');
    $('bundleCheckoutStarts').textContent=count('checkout_started');
    $('bundleOrders').textContent=count('order_completed');
    $('bundleUpgradeViews').textContent=count('upgrade_viewed');$('bundleUpgradeAccepted').textContent=count('upgrade_accepted');
    $('bundleConversion').textContent='Visit-to-order conversion: '+(visits?((count('order_completed')/visits)*100).toFixed(1):'0.0')+'% · Last 1,000 recorded events';
    const sources={};events.forEach(x=>{const source=x.utm_source||'Direct / untagged';sources[source]=(sources[source]||0)+1});
    $('bundleSourceRows').innerHTML=Object.keys(sources).sort((a,b)=>sources[b]-sources[a]).map(k=>'<tr><td>'+esc(k)+'</td><td>'+sources[k]+'</td></tr>').join('')||'<tr><td colspan="2">No campaign events yet.</td></tr>';
    const productCounts={};events.filter(x=>x.event_name==='product_selected'&&x.metadata?.product_id).forEach(x=>{const id=x.metadata.product_id;productCounts[id]=(productCounts[id]||0)+1});
    $('bundleTopProducts').innerHTML=Object.keys(productCounts).sort((a,b)=>productCounts[b]-productCounts[a]).slice(0,10).map(id=>'<tr><td>'+esc(products.find(p=>p.id===id)?.name||'Unknown product')+'</td><td>'+productCounts[id]+'</td></tr>').join('')||'<tr><td colspan="2">No selections yet.</td></tr>';
    if(er.error)$('bundleListMessage').textContent=er.error.message;
  }
  function edit(id){
    const o=offers.find(x=>x.id===id);if(!o)return;
    $('bundleEditorTitle').textContent='Edit bundle offer';$('bundleOfferId').value=o.id;$('bundleOfferKey').value=o.offer_key;
    $('bundleOfferName').value=o.name;$('bundleOfferQty').value=o.tattoo_quantity;$('bundleOfferPrice').value=o.bundle_price;
    $('bundleOfferBadge').value=o.badge||'';$('bundleOfferSort').value=o.sort_order;$('bundleOfferDescription').value=o.description||'';
    $('bundleOfferEnabled').checked=!!o.enabled;$('bundleOfferFeatured').checked=!!o.is_featured;$('bundleAllProducts').checked=!!o.all_active_products;
    $('bundleGiftEnabled').checked=!!o.gift_enabled;$('bundleGiftType').value=o.gift_type||'surprise_tattoo';
    $('bundleGiftName').value=o.gift_name||'';$('bundleGiftMessage').value=o.gift_message||'';$('bundleGiftCollection').value=o.gift_collection_id||'';
    $('bundleOfferStarts').value=localDate(o.starts_at);$('bundleOfferEnds').value=localDate(o.ends_at);
    renderProducts(links.filter(x=>x.offer_id===id).map(x=>x.product_id));$('bundleGiftProduct').value=o.gift_product_id||'';
    toggleEligibility();toggleGift();
  }
  async function save(){
    const id=$('bundleOfferId').value,key=$('bundleOfferKey').value.trim(),name=$('bundleOfferName').value.trim();
    const qty=Number($('bundleOfferQty').value),price=Number($('bundleOfferPrice').value),all=$('bundleAllProducts').checked;
    const selected=[...$('bundleEligibleProducts').querySelectorAll('input:checked')].map(x=>x.value);
    const giftEnabled=$('bundleGiftEnabled').checked,offerEnabled=$('bundleOfferEnabled').checked,type=$('bundleGiftType').value,giftProduct=$('bundleGiftProduct').value||null,giftCollection=$('bundleGiftCollection').value||null;
    const msg=$('bundleEditorMessage');msg.className='hint';msg.textContent='';
    if(!/^[a-z0-9-]{2,50}$/.test(key)||!name||!Number.isInteger(qty)||qty<1||qty>20||!Number.isFinite(price)||price<0){msg.textContent='Check the key, name, quantity and price.';return}
    if(!all&&!selected.length){msg.textContent='Choose eligible tattoos or enable all active products.';return}
    if(giftEnabled&&type==='specific_product'&&!giftProduct){msg.textContent='Choose a gift product.';return}
    if(giftEnabled&&type==='gift_collection'&&!giftCollection){msg.textContent='Choose a gift collection.';return}
    const start=$('bundleOfferStarts').value?new Date($('bundleOfferStarts').value).toISOString():null;
    const end=$('bundleOfferEnds').value?new Date($('bundleOfferEnds').value).toISOString():null;
    if(start&&end&&new Date(end)<=new Date(start)){msg.textContent='End date must be after start date.';return}
    const payload={offer_key:key,name,description:$('bundleOfferDescription').value.trim(),tattoo_quantity:qty,bundle_price:price,
      badge:$('bundleOfferBadge').value.trim()||null,is_featured:$('bundleOfferFeatured').checked,enabled:offerEnabled,
      all_active_products:all,gift_enabled:giftEnabled,gift_type:giftEnabled?type:null,
      gift_product_id:giftEnabled&&type==='specific_product'?giftProduct:null,gift_collection_id:giftEnabled&&type==='gift_collection'?giftCollection:null,gift_name:$('bundleGiftName').value.trim()||null,
      gift_message:$('bundleGiftMessage').value.trim(),starts_at:start,ends_at:end,
      sort_order:Number($('bundleOfferSort').value)||0,updated_at:new Date().toISOString()};
    const result=id?await db.from('bundle_offers').update(payload).eq('id',id).select().single():await db.from('bundle_offers').insert(payload).select().single();
    if(result.error){msg.textContent=result.error.message;return}
    const offerId=result.data.id;
    const del=await db.from('bundle_offer_products').delete().eq('offer_id',offerId);
    if(del.error){msg.textContent=del.error.message;return}
    if(!all){const ins=await db.from('bundle_offer_products').insert(selected.map(product_id=>({offer_id:offerId,product_id})));if(ins.error){msg.textContent=ins.error.message;return}}
    msg.className='success';msg.textContent='Offer saved. '+(giftEnabled?'Gift enabled. ':'')+(offerEnabled?'Offer active.':'Offer disabled.');
    await load();
  }
  async function saveSettings(){
    const payload={id:true,popup_enabled:$('bundlePopupEnabled').checked,popup_delay_seconds:Number($('bundlePopupDelay').value)||8,
      popup_cooldown_days:Number($('bundlePopupCooldown').value)||7,popup_title:$('bundlePopupTitle').value.trim(),
      popup_message:$('bundlePopupMessage').value.trim(),homepage_banner_enabled:$('bundleBannerEnabled').checked,
      homepage_banner_text:$('bundleBannerText').value.trim(),upgrade_enabled:$('bundleUpgradeEnabled').checked,updated_at:new Date().toISOString()};
    const r=await db.from('bundle_settings').upsert(payload,{onConflict:'id'});
    $('bundleSettingsMessage').className=r.error?'error':'success';$('bundleSettingsMessage').textContent=r.error?r.error.message:'Promotion settings saved.';
  }
  window.loadBundleOffers=load;window.newBundleOffer=reset;window.editBundleOffer=edit;
  window.saveBundleOffer=save;window.saveBundleSettings=saveSettings;
  window.toggleBundleEligibility=toggleEligibility;window.toggleBundleGift=toggleGift;window.toggleBundleGiftType=toggleGiftType;
})();