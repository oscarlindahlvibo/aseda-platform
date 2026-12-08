import { Outlet } from 'react-router-dom';
import { AuthProvider } from '@/lib/auth';

export default function RouteAuth({ admin = false }: { admin?: boolean }) {
  return (
    <AuthProvider checkAdmin={admin}>
      <Outlet />
    </AuthProvider>
  );
}
