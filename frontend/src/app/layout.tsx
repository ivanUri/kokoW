import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "KokoWatch",
  description: "Shopee price history and market intelligence",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="vi">
      <body>{children}</body>
    </html>
  );
}
