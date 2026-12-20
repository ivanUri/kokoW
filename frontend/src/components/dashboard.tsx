"use client";

import { FormEvent, useEffect, useState } from "react";
import { api } from "../lib/api";
import type { Price, Product, Shop } from "../generated/api";

export default function Dashboard() {
  const [shops, setShops] = useState<Shop[]>([]);
  const [products, setProducts] = useState<Product[]>([]);
  const [history, setHistory] = useState<Price[]>([]);
  const [selectedProduct, setSelectedProduct] = useState<string>("");
  const [shopUrl, setShopUrl] = useState("");
  const [productForm, setProductForm] = useState({ shop_id: "", name: "", url: "" });
  const [priceForm, setPriceForm] = useState({ product_id: "", variant_id: "", currency: "VND", listed_minor: "", current_minor: "", availability: "in_stock", observed_at: new Date().toISOString().slice(0, 10) });
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);

  async function refresh() {
    setLoading(true);
    try {
      const [nextShops, nextProducts] = await Promise.all([api.listShops(), api.listProducts()]);
      setShops(nextShops);
      setProducts(nextProducts);
      setProductForm((current) => ({ ...current, shop_id: current.shop_id || nextShops[0]?.id || "" }));
      setPriceForm((current) => ({ ...current, product_id: current.product_id || nextProducts[0]?.id || "" }));
      setError("");
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Không thể tải dữ liệu từ backend");
    } finally { setLoading(false); }
  }

  useEffect(() => { void refresh(); }, []);

  async function registerShop(event: FormEvent) {
    event.preventDefault();
    try { await api.registerShop({ url: shopUrl }); setShopUrl(""); await refresh(); }
    catch (cause) { setError(cause instanceof Error ? cause.message : "Không thể đăng ký shop"); }
  }

  async function registerProduct(event: FormEvent) {
    event.preventDefault();
    try { await api.registerProduct(productForm); setProductForm((current) => ({ ...current, name: "", url: "" })); await refresh(); }
    catch (cause) { setError(cause instanceof Error ? cause.message : "Không thể đăng ký product"); }
  }

  async function recordPrice(event: FormEvent) {
    event.preventDefault();
    try {
      await api.recordPrice({ ...priceForm, listed_minor: Number(priceForm.listed_minor), current_minor: Number(priceForm.current_minor) });
      await loadHistory(priceForm.product_id);
    } catch (cause) { setError(cause instanceof Error ? cause.message : "Không thể ghi nhận giá"); }
  }

  async function loadHistory(productId: string) {
    setSelectedProduct(productId);
    setPriceForm((current) => ({ ...current, product_id: productId }));
    try { setHistory(await api.priceHistory(productId)); setError(""); }
    catch (cause) { setError(cause instanceof Error ? cause.message : "Không thể tải lịch sử giá"); }
  }

  return <main className="shell">
    <span className="eyebrow">KokoW backend · Next.js frontend</span>
    <h1>KokoWatch</h1>
    <p className="lede">Dashboard này là frontend Next.js độc lập. Mọi dữ liệu được đọc và ghi qua generated client tới KokoW backend; không có dữ liệu mẫu trong giao diện.</p>
    {error && <div className="error">{error}</div>}
    <section className="grid">
      <article className="card">
        <div className="card-head"><h2>Shops</h2><button className="secondary" onClick={() => void refresh()} disabled={loading}>Làm mới</button></div>
        <form className="form-row" onSubmit={registerShop}><input required placeholder="https://shopee.vn/shop" value={shopUrl} onChange={(event) => setShopUrl(event.target.value)} /><button>Thêm</button></form>
        <div className="list">{shops.length === 0 ? <div className="empty">Chưa có shop trong backend.</div> : shops.map((shop) => <div className="list-item" key={shop.id}><span>{shop.url}</span><small className="muted">{shop.status}</small></div>)}</div>
      </article>
      <article className="card">
        <div className="card-head"><h2>Products</h2></div>
        <form className="stack" onSubmit={registerProduct}>
          <select required value={productForm.shop_id} onChange={(event) => setProductForm({ ...productForm, shop_id: event.target.value })}><option value="">Chọn shop</option>{shops.map((shop) => <option key={shop.id} value={shop.id}>{shop.url}</option>)}</select>
          <input required placeholder="Tên sản phẩm" value={productForm.name} onChange={(event) => setProductForm({ ...productForm, name: event.target.value })} />
          <div className="form-row"><input required placeholder="URL sản phẩm Shopee" value={productForm.url} onChange={(event) => setProductForm({ ...productForm, url: event.target.value })} /><button disabled={!productForm.shop_id}>Thêm</button></div>
        </form>
        <div className="list">{products.length === 0 ? <div className="empty">Chưa có product trong backend.</div> : products.map((product) => <div className="list-item" key={product.id}><span>{product.name}<br /><small className="muted">{product.url}</small></span><button className="secondary" onClick={() => void loadHistory(product.id)}>Lịch sử</button></div>)}</div>
      </article>
      <article className="card wide">
        <div className="card-head"><h2>Price observation</h2><span className="muted">minor units · không coi missing là zero</span></div>
        <form className="stack" onSubmit={recordPrice}>
          <div className="form-row"><select required value={priceForm.product_id} onChange={(event) => setPriceForm({ ...priceForm, product_id: event.target.value })}><option value="">Chọn product</option>{products.map((product) => <option key={product.id} value={product.id}>{product.name}</option>)}</select><input required placeholder="Variant/model ID" value={priceForm.variant_id} onChange={(event) => setPriceForm({ ...priceForm, variant_id: event.target.value })} /></div>
          <div className="form-row"><input required placeholder="Listed minor" inputMode="numeric" value={priceForm.listed_minor} onChange={(event) => setPriceForm({ ...priceForm, listed_minor: event.target.value })} /><input required placeholder="Current minor" inputMode="numeric" value={priceForm.current_minor} onChange={(event) => setPriceForm({ ...priceForm, current_minor: event.target.value })} /></div>
          <div className="form-row"><input required type="date" value={priceForm.observed_at} onChange={(event) => setPriceForm({ ...priceForm, observed_at: event.target.value })} /><select value={priceForm.availability} onChange={(event) => setPriceForm({ ...priceForm, availability: event.target.value })}><option value="in_stock">in_stock</option><option value="out_of_stock">out_of_stock</option><option value="unknown">unknown</option></select></div>
          <button disabled={!priceForm.product_id}>Ghi nhận giá</button>
        </form>
        <div className="list">{selectedProduct && history.length === 0 ? <div className="empty">Chưa có history cho product này.</div> : history.map((price) => <div className="list-item price" key={price.id}><span><strong>{price.current_minor.toLocaleString()} {price.currency}</strong><br /><small className="muted">{price.observed_at} · listed {price.listed_minor.toLocaleString()} · variant {price.variant_id}</small></span><small>{price.availability}</small></div>)}</div>
      </article>
    </section>
  </main>;
}
