from fastapi.testclient import TestClient
from api.demo import seed
from api.main import app
from uuid import uuid4
from datetime import datetime, timezone

def test_marketplace():
    keys=seed()
    c=TestClient(app)
    seller={"Authorization":"Bearer "+keys['manager']}
    buyer={"Authorization":"Bearer "+keys['buyer']}
    assert c.get('/health').status_code==200
    assert c.get('/v1/workspace',headers={"Authorization":"Bearer bad"}).status_code==401
    def view(h):
        return c.get('/v1/workspace',headers=h).json()
    assert view(buyer)['lots']==[]
    w=view(seller)
    site=w['sites'][0]['id']
    lot=w['lots'][0]['id']
    event=dict(kind='production',amount=30,request_id=str(uuid4()),occurred=datetime.now(timezone.utc).isoformat())
    url='/v1/lots/'+lot+'/events'
    assert c.post(url,headers=buyer,json=event).status_code==403
    for _ in range(2):
        assert c.post(url,headers=seller,json=event).status_code==200
    assert view(seller)['lots'][0]['free']==630
    assert c.post('/v1/forecasts',headers=seller,json=dict(site=site,field='A',hectares=10,product='MAIZE',variety='White',planted='2026-11-01',amount=30000,start='2027-05-01',end='2027-05-30')).status_code==201
    assert len(view(seller)['forecasts'])==1
    offers=c.post('/v1/search',headers=buyer,json=dict(product='EGG',lon=27.9,lat=-28.9,metres=20000,packs=15)).json()
    a=next(i for i in offers if i['available_packs']==21)
    assert 'lat' not in a
    payload=dict(offer=a['offer_id'],price_minor=6000,size=30,packs=15,request_id=str(uuid4()),checkout=str(uuid4()))
    order=c.post('/v1/holds',headers=buyer,json=payload).json()['order']
    assert c.post('/v1/holds',headers=buyer,json=payload).json()['order']==order
    url='/v1/orders/'+order+'/'
    assert c.post(url+'confirmed',headers=buyer).status_code==403
    for state in ['confirmed','collected','collected']:
        assert c.post(url+state,headers=seller).json()['state']==state
    assert view(seller)['lots'][0]['free']==180
    assert view(buyer)['orders'][0]['total_minor']==90000
