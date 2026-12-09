import { render, screen } from '@testing-library/react';
import { RouterProvider, createMemoryRouter } from 'react-router-dom';
import { describe, expect, it } from 'vitest';
import { routes } from './routes';

describe('routing', () => {
  it('shows the 404 page for an unknown path', async () => {
    const router = createMemoryRouter(routes, { initialEntries: ['/nope'] });

    render(<RouterProvider router={router} />);

    expect(
      await screen.findByRole('heading', { name: 'Ouch. Spikes.' }),
    ).toBeInTheDocument();
    expect(screen.getByText('Error 404')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: /back to safety/i })).toHaveAttribute(
      'href',
      '/',
    );
  });
});
