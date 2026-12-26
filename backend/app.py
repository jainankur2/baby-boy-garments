import os, time
from typing import Literal
from contextlib import asynccontextmanager
import psycopg
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

def connect():
    return psycopg.connect(os.environ['DATABASE_URL'])

@asynccontextmanager
async def lifespan(app):
    for attempt in range(60):
        try:
            with connect() as c:
                c.execute('CREATE TABLE IF NOT EXISTS products (id SERIAL PRIMARY KEY, name TEXT NOT NULL UNIQUE, price INTEGER NOT NULL)')
                c.execute('CREATE TABLE IF NOT EXISTS orders (id SERIAL PRIMARY KEY, total INTEGER NOT NULL, created_at TIMESTAMPTZ DEFAULT now())')
                c.execute('CREATE TABLE IF NOT EXISTS order_items (id SERIAL PRIMARY KEY, order_id INTEGER REFERENCES orders(id), product_id INTEGER REFERENCES products(id), size TEXT NOT NULL, price INTEGER NOT NULL)')
                for name, price in [('Blue cotton romper',499),('Baby boy kurta',799),('Striped T-shirt',349)]:
                    c.execute('INSERT INTO products(name,price) VALUES (%s,%s) ON CONFLICT(name) DO NOTHING',(name,price))
            break
        except psycopg.OperationalError:
            if attempt == 59: raise
            time.sleep(2)
    yield

app = FastAPI(lifespan=lifespan)
class Item(BaseModel):
    product_id: int
    size: Literal['0-3m','3-6m','6-12m','12-24m']
class Order(BaseModel):
    items: list[Item] = Field(min_length=1,max_length=50)
@app.get('/health')
def health():
    return {'status':'ok'}
@app.get('/products')
def products():
    with connect() as c:
        return [dict(zip(('id','name','price'),r)) for r in c.execute('SELECT id,name,price FROM products ORDER BY id')]
@app.post('/orders')
def order(body: Order):
    with connect() as c:
        lines=[]
        for item in body.items:
            row=c.execute('SELECT price FROM products WHERE id=%s',(item.product_id,)).fetchone()
            if not row: raise HTTPException(400,'Unknown product')
            lines.append((item.product_id,item.size,row[0]))
        total=sum(x[2] for x in lines)
        oid=c.execute('INSERT INTO orders(total) VALUES (%s) RETURNING id',(total,)).fetchone()[0]
        for pid,size,price in lines:
            c.execute('INSERT INTO order_items(order_id,product_id,size,price) VALUES (%s,%s,%s,%s)',(oid,pid,size,price))
        return {'id':oid,'total':total,'status':'demo'}
