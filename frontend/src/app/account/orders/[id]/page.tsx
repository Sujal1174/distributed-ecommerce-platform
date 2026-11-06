"use client";

import { useState, useEffect } from "react";
import axios from "axios";
import { useParams } from "next/navigation";
import { orderApi } from "@/lib/api";
import { Order } from "@/types";
import { formatPrice } from "@/lib/utils";
import { Badge } from "@/components/ui/badge";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/contexts/AuthContext";

export default function OrderDetailPage() {
  const { id } = useParams<{ id: string }>();
  const [order, setOrder] = useState<Order | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);
  const { user } = useAuth();

  useEffect(() => {
    let active = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let polls = 0;
    async function fetchOrder() {
      try {
        const { data } = await orderApi.get<Order>(`/orders/${id}`);
        if (!active) return;
        setOrder(data);
        if (data.paymentMethod === "stripe" && data.status === "pending" && !data.paidAt && polls++ < 20) {
          timer = setTimeout(fetchOrder, 3000);
        }
      } catch {
        if (active) setError("Unable to load order. Please refresh or sign in again.");
      } finally {
        if (active) setLoading(false);
      }
    }
    fetchOrder();
    return () => { active = false; if (timer) clearTimeout(timer); };
  }, [id, refresh]);

  const paymentAction = async (cancel: boolean) => {
    if (busy) return;
    if (cancel && !window.confirm("Cancel this unpaid test order and release its reserved stock?")) return;
    setBusy(true);
    setError("");
    try {
      const { data } = await orderApi.post(`/orders/${id}/payment${cancel ? "/cancel" : ""}`);
      if (cancel) {
        setOrder(data);
        setRefresh(v => v + 1);
      } else if (typeof data.checkoutUrl === "string" && data.checkoutUrl.startsWith("https://checkout.stripe.com/")) {
        window.location.assign(data.checkoutUrl);
      } else {
        setError("Unable to open Stripe checkout.");
      }
    } catch (err) {
      setError(axios.isAxiosError(err) ? err.response?.data?.error || "Payment action failed. Reload the order before retrying." : "Payment action failed.");
      setRefresh(v => v + 1);
    } finally {
      setBusy(false);
    }
  };

  if (loading) return null;
  if (!order) return <div className="container mx-auto px-4 py-8">{error || "Order not found"}</div>;

  return (
    <div className="container mx-auto px-4 py-8 max-w-2xl">
      <h1 className="text-3xl font-bold mb-8">Order Details</h1>

      <Card className="mb-6">
        <CardHeader>
          <div className="flex items-center justify-between">
            <CardTitle>Order #{order.id.slice(0, 8)}</CardTitle>
            <Badge variant={order.status === "delivered" ? "success" : "default"}>
              {order.status}
            </Badge>
          </div>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="text-sm text-muted-foreground">
            Placed on {new Date(order.createdAt).toLocaleDateString()}
          </div>

          <div className="border-t pt-4 space-y-3">
            <h3 className="font-semibold">Payment</h3>
            {order.paymentMethod === "stripe" ? (
              <>
                <p className="text-sm">{order.paidAt ? "Test payment confirmed" : order.status === "cancelled" ? "Cancelled — unpaid" : "Awaiting Stripe test payment confirmation"}</p>
                {!order.paidAt && order.status === "pending" && <p className="text-sm text-muted-foreground">Payment status updates after server verification. Use test cards only.</p>}
                {!order.paidAt && user?.id === order.userId && ["pending", "cancelled"].includes(order.status) && (
                  <div className="flex flex-wrap gap-2">
                    {order.status === "pending" && <Button disabled={busy} onClick={() => paymentAction(false)}>Resume test payment</Button>}
                    {order.checkoutSessionId && <Button variant="outline" disabled={busy} onClick={() => paymentAction(true)}>{order.status === "cancelled" ? "Verify cancellation" : "Cancel unpaid order"}</Button>}
                    <Button variant="outline" disabled={busy} onClick={() => setRefresh(v => v + 1)}>Refresh status</Button>
                  </div>
                )}
              </>
            ) : <p className="text-sm text-muted-foreground">Demo checkout — no payment collected.</p>}
            {error && <p role="alert" className="text-sm text-red-600">{error}</p>}
          </div>

          <div className="border-t pt-4">
            <h3 className="font-semibold mb-2">Items</h3>
            {order.items.map((item) => (
              <div key={item.id} className="flex justify-between text-sm py-1">
                <span>
                  {item.name} x{item.quantity}
                </span>
                <span>{formatPrice(item.price * item.quantity)}</span>
              </div>
            ))}
          </div>

          <div className="border-t pt-4 space-y-1">
            <div className="flex justify-between text-sm">
              <span>Subtotal</span>
              <span>{formatPrice(order.subtotal)}</span>
            </div>
            <div className="flex justify-between text-sm">
              <span>Shipping</span>
              <span>{order.shipping === 0 ? "Free" : formatPrice(order.shipping)}</span>
            </div>
            {order.discount > 0 && (
              <div className="flex justify-between text-sm">
                <span>Discount</span>
                <span>-{formatPrice(order.discount)}</span>
              </div>
            )}
            <div className="flex justify-between font-bold text-lg pt-2 border-t">
              <span>Total</span>
              <span>{formatPrice(order.total)}</span>
            </div>
          </div>

          {order.trackingNumber && (
            <div className="border-t pt-4">
              <h3 className="font-semibold mb-2">Tracking</h3>
              <p className="text-sm">Tracking Number: {order.trackingNumber}</p>
              {order.estimatedDelivery && (
                <p className="text-sm">
                  Estimated Delivery: {new Date(order.estimatedDelivery).toLocaleDateString()}
                </p>
              )}
            </div>
          )}

          <div className="border-t pt-4">
            <h3 className="font-semibold mb-2">Shipping Address</h3>
            {order.shippingAddress && (
              <div className="text-sm text-muted-foreground">
                <p>{(order.shippingAddress as any).street}</p>
                <p>
                  {(order.shippingAddress as any).city}, {(order.shippingAddress as any).state}{" "}
                  {(order.shippingAddress as any).zip}
                </p>
                <p>{(order.shippingAddress as any).country}</p>
              </div>
            )}
          </div>
        </CardContent>
      </Card>
    </div>
  );
}
