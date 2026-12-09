import { render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { CropTile, type CropElement } from './CropTile';

describe('CropTile', () => {
  describe('standalone image branch (element.src set)', () => {
    const cherry: CropElement = {
      name: 'Cherries',
      x: 0,
      y: 0,
      w: 16,
      h: 8,
      src: '/img/cherry.png',
    };

    it('renders an <img> scaled so the longest side equals displaySize', () => {
      render(<CropTile element={cherry} displaySize={64} className="bob" />);

      const img = screen.getByRole('img', { name: 'Cherries' });
      expect(img.tagName).toBe('IMG');
      expect(img).toHaveAttribute('src', '/img/cherry.png');
      expect(img).toHaveClass('pixel-art', 'bob');
      // w=16 is the longest side → scale 4.
      expect(img).toHaveStyle({ width: '64px', height: '32px' });
    });

    it('prefers ariaLabel over element.name for alt text', () => {
      render(<CropTile element={cherry} ariaLabel="A tasty cherry" />);

      expect(screen.getByRole('img', { name: 'A tasty cherry' })).toHaveAttribute(
        'alt',
        'A tasty cherry',
      );
    });
  });

  describe('sprite-sheet crop branch (no element.src)', () => {
    const spikes: CropElement = { name: 'Spikes', x: 260, y: 380, w: 165, h: 65 };

    it('renders a <div> that crops the sheet via background styles', () => {
      render(<CropTile element={spikes} displaySize={330} ariaLabel="Spikes" />);

      const tile = screen.getByRole('img', { name: 'Spikes' });
      expect(tile.tagName).toBe('DIV');
      expect(tile).toHaveClass('pixel-art');
      // w=165 is the longest side → scale 2.
      expect(tile).toHaveStyle({
        width: '330px',
        height: '130px',
        backgroundImage: 'url(/img/yum-jump-screenshot.png)',
        backgroundSize: '3846px 2166px',
        backgroundPosition: '-520px -760px',
      });
    });

    it('omits role="img" but keeps aria-label when no ariaLabel is given', () => {
      const { container } = render(<CropTile element={spikes} />);

      const tile = container.firstElementChild as HTMLElement;
      expect(tile.tagName).toBe('DIV');
      expect(tile).not.toHaveAttribute('role');
      expect(tile).toHaveAttribute('aria-label', 'Spikes');
    });
  });
});
