import { screen } from "@testing-library/react";
import { renderPage } from "../render";
import Header from '@/app/components/layouts/header/Header';

describe('Header', () => {
  it('renders the logo with the correct attributes', async () => {
    await renderPage(<Header />);
    const linkElement = screen.getByRole('link');
    expect(linkElement).toBeInTheDocument();
    expect(linkElement).toHaveAttribute('href', '/');

    const imgElement = screen.getByAltText('logo');
    expect(imgElement).toBeInTheDocument();
    expect(imgElement).toHaveAttribute('src', '/logo.png');
    expect(imgElement).toHaveAttribute('width', '148');
    expect(imgElement).toHaveAttribute('height', '35');
  });
});
