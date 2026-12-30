
import { createClient } from 'npm:@supabase/supabase-js@2.120.1';
const env=(n:string)=>{const v=Deno.env.get(n);if(!v)throw new Error('Missing configuration');return v;};
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin'};
const json=(status:number,body:unknown)=>new Response(JSON.stringify(body),{status,headers:{...headers,'Content-Type':'application/json','Cache-Control':'no-store'}});
Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return json(405,{error:'Méthode non autorisée'});
 try{
  const raw=await req.text();if(new TextEncoder().encode(raw).length>16384)return json(413,{error:'Charge trop importante'});
  let body;try{body=JSON.parse(raw);}catch{return json(400,{error:'JSON invalide'});}
  const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if(!body||!Array.isArray(body.ids)||body.ids.length>50||body.ids.some((id:unknown)=>typeof id!=='string'||!uuid.test(id)))return json(422,{error:'IDs invalides'});
  const ids=[...new Set<string>(body.ids)];if(!ids.length)return json(200,{items:{}});
  const client=createClient(env('SUPABASE_URL'),env('SUPABASE_SERVICE_ROLE_KEY'),{auth:{persistSession:false,autoRefreshToken:false}});
  const {data,error}=await client.from('media_items')
   .select('id,storage_bucket,storage_path,cover_path,artist_profiles!inner(publication_status)')
   .in('id',ids).eq('storage_bucket','dsk-media').eq('publication_status','approved')
   .eq('artist_profiles.publication_status','published');
  if(error)return json(503,{error:'Catalogue indisponible'});
  const rows=data||[];
  const paths=[...new Set(rows.flatMap((row:any)=>[row.storage_path,row.cover_path]).filter(Boolean))] as string[];
  if(!paths.length)return json(200,{items:{}});
  const {data:signed,error:storageError}=await client.storage.from('dsk-media').createSignedUrls(paths,900);
  if(storageError)return json(503,{error:'Storage indisponible'});
  const urls=new Map((signed||[]).filter((item:any)=>!item.error&&item.signedUrl).map((item:any)=>[item.path,item.signedUrl]));
  const items=Object.fromEntries(rows.map((row:any)=>[row.id,{audio:urls.get(row.storage_path)||null,cover:urls.get(row.cover_path)||null}]));
  return json(200,{items});
 }catch(error){console.error('[DSK] catalog-media',error instanceof Error?error.name:'error');return json(500,{error:'Service indisponible'});}
});
