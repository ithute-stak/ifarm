"""Two independent sessions. Run ONLY in a disposable test database. Commits fixtures."""
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
import psycopg
import uuid
def uid():return uuid.uuid4()
vendor,manager,site,farm,pick,lot,offer=[uid() for _ in range(7)]
buyers=[(uid(),uid()) for _ in range(2)]
def ctx(c,o,u):
    c.execute('set local search_path=ifarm,public')
    c.execute("select set_config('app.org_id',%s,true),set_config('app.actor_id',%s,true)",(str(o),str(u)))
with psycopg.connect() as c:
    ctx(c,vendor,manager)
    for o,u in [(vendor,manager)]+buyers:
        c.execute("insert into account(id,issuer,subject) values(%s,'test',%s)",(u,str(u)))
        c.execute("insert into organisation(id,name,kind) values(%s,'race fixture','test')",(o,))
        c.execute("insert into membership(org_id,account_id,role_code) values(%s,%s,'owner')",(o,u))
    c.execute("insert into farm(id,org_id,name,district_id,village) select %s,%s,'farm',id,'demo' from district where name='Leribe'",(farm,vendor))
    c.execute("insert into site(id,org_id,farm_id,name,position) values(%s,%s,%s,'farm','POINT(28 -29)')",(site,vendor,farm))
    c.execute("insert into pickup(id,org_id,site_id,area_name,centre) values(%s,%s,%s,'demo','POINT(28 -29)')",(pick,vendor,site))
    c.execute("insert into lot(id,org_id,site_id,product_id,code,status) select %s,%s,%s,id,'demo','released' from product where code='EGG'",(lot,vendor,site))
    c.execute("select post_stock(%s,%s,'opening',600,now())",(lot,uid()))
    c.execute("insert into offer(id,org_id,lot_id,pickup_id,pack_name,pack_size,price_minor,currency,valid_until) values(%s,%s,%s,%s,'tray',30,6000,'LSL',now()+interval '1 day')",(offer,vendor,lot,pick))
gate=Barrier(2,timeout=10)
def compete(pair):
    try:
        with psycopg.connect() as c:
            ctx(c,*pair)
            c.execute('set local role ifarm_runtime')
            gate.wait()
            c.execute("select hold_offer(%s,15,6000,30,%s,%s)",(offer,uid(),uid()))
        return 'held'
    except psycopg.errors.RaiseException as e:
        if e.diag.message_primary!='offer unavailable': raise
        return 'unavailable'
with ThreadPoolExecutor(max_workers=2) as pool: outcomes=sorted(pool.map(compete,buyers))
with psycopg.connect() as c:
    remaining=c.execute('select ifarm.free_units(%s)',(lot,)).fetchone()[0]
    assert outcomes==['held','unavailable'] and remaining==150,(outcomes,remaining)
    print('PASS two buyers, one hold, five trays left')
