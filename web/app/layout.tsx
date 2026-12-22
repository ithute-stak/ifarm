import "leaflet/dist/leaflet.css";
import "./style.css";
export const metadata = {
  title: "iFarm | Lesotho",
  description: "Local farm production and reservations",
};
export default function Layout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
