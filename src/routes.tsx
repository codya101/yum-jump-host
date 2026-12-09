import type { RouteObject } from 'react-router-dom';
import App from './App';
import Home from './pages/Home';
import About from './pages/About';
import Play from './pages/Play';
import NotFound from './pages/NotFound';

export const routes: RouteObject[] = [
  {
    path: '/',
    element: <App />,
    errorElement: <NotFound />,
    children: [
      { index: true, element: <Home /> },
      { path: 'about', element: <About /> },
      { path: 'play', element: <Play /> },
      { path: '*', element: <NotFound /> },
    ],
  },
];
