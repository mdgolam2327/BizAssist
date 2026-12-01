export type FinanceRange={from:string;to:string;label:string};
function day(date:Date){return date.toISOString().slice(0,10)}
function shift(value:string,n:number){const d=new Date(`${value}T00:00:00Z`);d.setUTCDate(d.getUTCDate()+n);return day(d)}
function monthStart(value:string){return `${value.slice(0,7)}-01`}
export function resolveFinanceRange(range:string|undefined,from:string|undefined,to:string|undefined,timezone:string):FinanceRange{
  const parts=new Intl.DateTimeFormat('en-CA',{timeZone:timezone,year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());
  const today=`${parts.find(x=>x.type==='year')?.value}-${parts.find(x=>x.type==='month')?.value}-${parts.find(x=>x.type==='day')?.value}`;
  if(range==='custom'&&from&&to&&/^\d{4}-\d{2}-\d{2}$/.test(from)&&/^\d{4}-\d{2}-\d{2}$/.test(to)&&from<=to)return {from,to,label:`${from} to ${to}`};
  if(range==='today')return {from:today,to:today,label:'Today'};
  if(range==='yesterday'){const d=shift(today,-1);return {from:d,to:d,label:'Yesterday'};}
  if(range==='week'){const start=shift(today,-((new Date(`${today}T00:00:00Z`).getUTCDay()+6)%7));return {from:start,to:today,label:'This week'};}
  if(range==='last_month'){const end=shift(monthStart(today),-1);const start=monthStart(end);return {from:start,to:end,label:'Last month'};}
  const start=monthStart(today);return {from:start,to:today,label:range==='month'||!range?'This month':'This month'};
}
export function previousRange(range:FinanceRange){const count=Math.floor((Date.parse(`${range.to}T00:00:00Z`)-Date.parse(`${range.from}T00:00:00Z`))/86400000)+1;const to=shift(range.from,-1);return {from:shift(to,-count+1),to};}
