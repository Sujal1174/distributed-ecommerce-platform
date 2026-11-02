"use client";

import { useState, useEffect } from "react";
import { isAxiosError } from "axios";
import { useAuth } from "@/contexts/AuthContext";
import { useRouter } from "next/navigation";
import { productApi } from "@/lib/api";
import { Product, Category } from "@/types";
import { formatPrice } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";

export default function AdminPage() {
  const { user, loading } = useAuth();
  const router = useRouter();
  const [products, setProducts] = useState<Product[]>([]);
  const [categories, setCategories] = useState<Category[]>([]);
  const [showForm, setShowForm] = useState(false);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editingVersion, setEditingVersion] = useState<number | null>(null);
  const [error, setError] = useState("");
  const [form, setForm] = useState({
    name: "",
    slug: "",
    description: "",
    price: "",
    stock: "",
    categoryId: "",
    featured: false,
  });

  useEffect(() => {
    if (!loading && (!user || user.role !== "ADMIN")) {
      router.push("/");
      return;
    }
    if (user?.role === "ADMIN") void loadData().catch(() => setError("Unable to load products."));
  }, [user, loading, router]);

  const loadData = async () => {
    const [prodRes, catRes] = await Promise.all([
      productApi.get("/products", { params: { limit: 100 } }),
      productApi.get("/categories"),
    ]);
    setProducts(prodRes.data.products);
    setCategories(catRes.data);
  };

  const handleCreate = async (e: React.FormEvent) => {
    e.preventDefault();
    setError("");
    try {
      const payload = {
        ...form,
        price: parseFloat(form.price),
        stock: parseInt(form.stock, 10),
      };
      if (editingId) await productApi.put(`/products/${editingId}`, { ...payload, expectedVersion: editingVersion });
      else await productApi.post("/products", payload);
      setShowForm(false);
      setEditingId(null);
      setEditingVersion(null);
      setForm({ name: "", slug: "", description: "", price: "", stock: "", categoryId: "", featured: false });
      await loadData();
    } catch (err) {
      if (isAxiosError(err) && err.response?.data?.code === "VERSION_CONFLICT") {
        setError("This product changed while you were editing. Reload the page and reopen the product before saving.");
      } else {
        setError("Unable to save product. Check the fields and try again.");
      }
    }
  };

  const handleEdit = (product: Product) => {
    setEditingId(product.id);
    setEditingVersion(product.version);
    setForm({ name: product.name, slug: product.slug, description: product.description, price: String(product.price), stock: String(product.stock), categoryId: product.categoryId, featured: product.featured });
    setShowForm(true);
  };

  const handleDelete = async (id: string) => {
    if (!confirm("Are you sure?")) return;
    try {
      await productApi.delete(`/products/${id}`);
      await loadData();
    } catch { setError("Unable to delete product."); }
  };

  if (loading || user?.role !== "ADMIN") return null;

  return (
    <div className="container mx-auto px-4 py-8">
      <div className="flex items-center justify-between mb-8">
        <h1 className="text-3xl font-bold">Admin Dashboard</h1>
        <Button onClick={() => { setShowForm(!showForm); setEditingId(null); setForm({ name: "", slug: "", description: "", price: "", stock: "", categoryId: "", featured: false }); }}>
          {showForm ? "Cancel" : "Add Product"}
        </Button>
      </div>
      {error && <p role="alert" className="text-sm text-red-600 mb-4">{error}</p>}

      {showForm && (
        <Card className="mb-8">
          <CardHeader>
            <CardTitle>{editingId ? "Edit Product" : "New Product"}</CardTitle>
          </CardHeader>
          <CardContent>
            <form onSubmit={handleCreate} className="space-y-4">
              <div className="grid grid-cols-2 gap-4">
                <Input
                  placeholder="Name"
                  value={form.name}
                  onChange={(e) => setForm({ ...form, name: e.target.value })}
                  required
                />
                <Input
                  placeholder="Slug"
                  value={form.slug}
                  onChange={(e) => setForm({ ...form, slug: e.target.value })}
                  required
                />
              </div>
              <textarea
                className="w-full border rounded-md p-3 bg-background"
                placeholder="Description"
                rows={3}
                value={form.description}
                onChange={(e) => setForm({ ...form, description: e.target.value })}
                required
              />
              <div className="grid grid-cols-3 gap-4">
                <Input
                  type="number"
                  step="0.01"
                  placeholder="Price"
                  value={form.price}
                  onChange={(e) => setForm({ ...form, price: e.target.value })}
                  required
                />
                <Input
                  type="number"
                  placeholder="Stock"
                  value={form.stock}
                  onChange={(e) => setForm({ ...form, stock: e.target.value })}
                  required
                />
                <select
                  className="border rounded-md px-3 py-2 bg-background"
                  value={form.categoryId}
                  onChange={(e) => setForm({ ...form, categoryId: e.target.value })}
                  required
                >
                  <option value="">Select category</option>
                  {categories.map((cat) => (
                    <option key={cat.id} value={cat.id}>
                      {cat.name}
                    </option>
                  ))}
                </select>
              </div>
              <label className="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={form.featured}
                  onChange={(e) => setForm({ ...form, featured: e.target.checked })}
                />
                Featured product
              </label>
              <Button type="submit">{editingId ? "Save Changes" : "Create Product"}</Button>
            </form>
          </CardContent>
        </Card>
      )}

      <Card>
        <CardHeader>
          <CardTitle>Products ({products.length})</CardTitle>
        </CardHeader>
        <CardContent>
          <div className="space-y-2">
            {products.map((product) => (
              <div
                key={product.id}
                className="flex items-center justify-between p-3 border rounded-md"
              >
                <div>
                  <span className="font-medium">{product.name}</span>
                  <span className="text-sm text-muted-foreground ml-2">
                    {formatPrice(product.price)} - Stock: {product.stock}
                  </span>
                </div>
                <div className="flex gap-2">
                  <Button variant="outline" size="sm" onClick={() => handleEdit(product)}>Edit</Button>
                  <Button variant="destructive" size="sm" onClick={() => handleDelete(product.id)}>Delete</Button>
                </div>
              </div>
            ))}
          </div>
        </CardContent>
      </Card>
    </div>
  );
}
