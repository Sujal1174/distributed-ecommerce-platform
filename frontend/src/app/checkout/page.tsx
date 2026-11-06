"use client";

import { useEffect, useState } from "react";
import axios from "axios";
import { useRouter } from "next/navigation";
import { useCart } from "@/contexts/CartContext";
import { useAuth } from "@/contexts/AuthContext";
import { orderApi } from "@/lib/api";
import { formatPrice } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import Link from "next/link";

export default function CheckoutPage() {
  const { items, total, clearCart } = useCart();
  const { user } = useAuth();
  const router = useRouter();
  const [loading, setLoading] = useState(false);
  const [mode, setMode] = useState<"demo" | "stripe" | "unavailable">("unavailable");
  const [error, setError] = useState("");
  useEffect(() => {
    orderApi.get("/checkout/config")
      .then(({ data }) => setMode(data.mode === "demo" || data.mode === "stripe" ? data.mode : "unavailable"))
      .catch(() => setError("Checkout is temporarily unavailable."));
  }, []);
  const [form, setForm] = useState({
    street: "",
    city: "",
    state: "",
    zip: "",
    country: "US",
  });

  if (!user) {
    return (
      <div className="container mx-auto px-4 py-16 text-center">
        <h1 className="text-2xl font-bold mb-4">Sign in to checkout</h1>
        <Link href="/auth/login">
          <Button>Sign In</Button>
        </Link>
      </div>
    );
  }

  if (items.length === 0) {
    return (
      <div className="container mx-auto px-4 py-16 text-center">
        <h1 className="text-2xl font-bold mb-4">Your cart is empty</h1>
        <Link href="/">
          <Button>Continue Shopping</Button>
        </Link>
      </div>
    );
  }

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (mode === "unavailable" || loading) return;
    setLoading(true);
    setError("");

    try {
      const { data } = await orderApi.post("/orders", {
        items: items.map((item) => ({
          productId: item.productId,
          name: item.name,
          price: item.price,
          quantity: item.quantity,
          image: item.image,
        })),
        shippingAddress: form,
        paymentMethod: mode,
      });

      clearCart();
      if (mode === "stripe" && typeof data.checkoutUrl === "string" && data.checkoutUrl.startsWith("https://checkout.stripe.com/")) {
        window.location.assign(data.checkoutUrl);
      } else {
        router.push(`/account/orders/${data.order.id}`);
      }
    } catch (err) {
      const existingOrderId = axios.isAxiosError(err) ? err.response?.data?.orderId : null;
      if (mode === "stripe" && typeof existingOrderId === "string" && /^[a-f0-9-]{36}$/i.test(existingOrderId)) {
        clearCart();
        router.push(`/account/orders/${existingOrderId}`);
        return;
      }
      setError(axios.isAxiosError(err) && err.response?.data?.error ? err.response.data.error : mode === "stripe" ? "Checkout outcome unknown. Check your orders before retrying." : "Checkout failed. Please try again.");
    } finally {
      setLoading(false);
    }
  };

  const shipping = total > 100 ? 0 : 10;

  return (
    <div className="container mx-auto px-4 py-8">
      <h1 className="text-3xl font-bold mb-8">Checkout</h1>

      <div className="grid lg:grid-cols-3 gap-8">
        <form onSubmit={handleSubmit} className="lg:col-span-2 space-y-6">
          <Card>
            <CardHeader>
              <CardTitle>Shipping Address</CardTitle>
            </CardHeader>
            <CardContent className="space-y-4">
              <Input
                placeholder="Street Address"
                value={form.street}
                onChange={(e) => setForm({ ...form, street: e.target.value })}
                required
              />
              <div className="grid grid-cols-2 gap-4">
                <Input
                  placeholder="City"
                  value={form.city}
                  onChange={(e) => setForm({ ...form, city: e.target.value })}
                  required
                />
                <Input
                  placeholder="State"
                  value={form.state}
                  onChange={(e) => setForm({ ...form, state: e.target.value })}
                  required
                />
              </div>
              <div className="grid grid-cols-2 gap-4">
                <Input
                  placeholder="ZIP Code"
                  value={form.zip}
                  onChange={(e) => setForm({ ...form, zip: e.target.value })}
                  required
                />
                <Input
                  placeholder="Country"
                  value={form.country}
                  onChange={(e) => setForm({ ...form, country: e.target.value })}
                  required
                />
              </div>
            </CardContent>
          </Card>

          {error && <p role="alert" className="text-sm text-red-600">{error}</p>}
          <p className="text-sm text-muted-foreground">{mode === "demo" ? "Demo checkout: no money will be charged." : mode === "stripe" ? "Stripe test checkout: use test card details only. No real payment will be charged." : "Checkout is temporarily unavailable."}</p>
          <Button type="submit" size="lg" className="w-full" disabled={loading || mode === "unavailable"}>
            {loading ? "Processing..." : mode === "stripe" ? "Continue to Stripe (test mode)" : "Place demo order"}
          </Button>
        </form>

        <div>
          <Card>
            <CardHeader>
              <CardTitle>Order Summary</CardTitle>
            </CardHeader>
            <CardContent className="space-y-4">
              {items.map((item) => (
                <div key={item.productId} className="flex justify-between text-sm">
                  <span>
                    {item.name} x{item.quantity}
                  </span>
                  <span>{formatPrice(item.price * item.quantity)}</span>
                </div>
              ))}
              <div className="border-t pt-4">
                <div className="flex justify-between">
                  <span>Subtotal</span>
                  <span>{formatPrice(total)}</span>
                </div>
                <div className="flex justify-between">
                  <span>Shipping</span>
                  <span>{shipping === 0 ? "Free" : formatPrice(shipping)}</span>
                </div>
                <div className="flex justify-between font-bold text-lg mt-2">
                  <span>Total</span>
                  <span>{formatPrice(total + shipping)}</span>
                </div>
              </div>
            </CardContent>
          </Card>
        </div>
      </div>
    </div>
  );
}
