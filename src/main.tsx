import { createRoot } from 'react-dom/client';
import App from './App.tsx';
import { OAuthConsentPage } from './pages/OAuthConsentPage';
import './index.css';

const Root = window.location.pathname === '/oauth/consent' ? OAuthConsentPage : App;

createRoot(document.getElementById('root')!).render(<Root />);
