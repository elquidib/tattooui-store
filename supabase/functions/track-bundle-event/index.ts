import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://tattooui.com",
  "https://www.tattooui.com",
  "https://tattooui-store.pages.dev",
]);
const allowedEvents = new Set([
  "landing_view","offer_view","offer_selected","product_selected","product_removed",
  "selection_completed","gift_view","checkout_started","upgrade_viewed","upgrade_accepted"
]);
const isAllowedOrigin = (origin: string) => allowedOrigins.has(origin) || /^https:\/\/[a-z0-9-]+\.tattooui-store\.pages\.dev$/.test(origin);
const cors = (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  return {
    "Access-Control-Allow-Origin": isAllowedOrigin(origin) ? origin : "",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Content-Type": "application/json",
    "Vary": "Origin",
  };
};
const json = (req: Request, body: unknown, status=200) =>
  new Response(JSON.stringify(body), {status, headers:cors(req)});
const clean = (v: unknown, max=200) => {
  const value=String(v??"").trim();
  return value ? value.slice(0,max) : null;
};

Deno.serve(async (req) => {
  const origin=req.headers.get("Origin")||"";
  if(origin && !isAllowedOrigin(origin)) return json(req,{error:"Origin not allowed."},403);
  if(req.method==="OPTIONS") return new Response(null,{status:204,headers:cors(req)});
  if(req.method!=="POST") return json(req,{error:"Method not allowed."},405);
  if(Number(req.headers.get("Content-Length")||0)>12000) return json(req,{error:"Request too large."},413);
  let body:any;
  try{body=await req.json()}catch{return json(req,{error:"Invalid request."},400)}
  const eventName=clean(body?.event_name,40);
  const sessionId=clean(body?.session_id,100);
  if(!eventName || !allowedEvents.has(eventName)) return json(req,{error:"Invalid event."},400);
  if(!sessionId || sessionId.length<8) return json(req,{error:"Invalid session."},400);
  const supabaseUrl=Deno.env.get("SUPABASE_URL");
  const serviceRoleKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if(!supabaseUrl||!serviceRoleKey) return json(req,{error:"Analytics unavailable."},503);
  const supabase=createClient(supabaseUrl,serviceRoleKey,{auth:{persistSession:false,autoRefreshToken:false}});
  const since=new Date(Date.now()-5*60*1000).toISOString();
  const {count:recentCount,error:rateError}=await supabase.from("bundle_events")
    .select("id",{count:"exact",head:true}).eq("session_id",sessionId).gte("created_at",since);
  if(rateError) return json(req,{error:"Analytics temporarily unavailable."},503);
  if((recentCount||0)>=40) return json(req,{error:"Too many events for this session."},429);
  const offerId=clean(body?.offer_id,64);
  const metadata=body?.metadata && typeof body.metadata==="object" && !Array.isArray(body.metadata) ? body.metadata : {};
  const safeMetadata={
    tattoo_quantity:Number.isFinite(Number(metadata.tattoo_quantity))?Number(metadata.tattoo_quantity):undefined,
    bundle_price:Number.isFinite(Number(metadata.bundle_price))?Number(metadata.bundle_price):undefined,
    selected_count:Number.isFinite(Number(metadata.selected_count))?Number(metadata.selected_count):undefined,
    product_id:clean(metadata.product_id,64)||undefined,
    step:clean(metadata.step,40)||undefined,
  };
  const row={
    event_name:eventName,
    offer_id:offerId,
    session_id:sessionId,
    metadata:safeMetadata,
    utm_source:clean(body?.utm_source),
    utm_medium:clean(body?.utm_medium),
    utm_campaign:clean(body?.utm_campaign),
    utm_content:clean(body?.utm_content),
    utm_term:clean(body?.utm_term),
  };
  const {error}=await supabase.from("bundle_events").insert(row);
  if(error){console.error("Bundle event insert failed:",error);return json(req,{error:"Could not record event."},400)}
  return json(req,{ok:true});
});