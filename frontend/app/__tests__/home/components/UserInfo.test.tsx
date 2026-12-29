import UserInfo from "@/app/features/home/components/userInfo/UserInfo";
import styles from "@/app/features/home/components/userInfo/UserInfo.module.scss";
import { screen, fireEvent, waitFor } from '@testing-library/react';
import { renderPage } from "../../render";

describe('UserInfo', () => {
  const mockName = 'John Doe';
  const mockCoin = 100;

  beforeEach(() => {
    vi.stubGlobal('fetch', vi.fn(() => Promise.resolve(new Response())));
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it('toggles modal open and close class when userInfoContainer is clicked', async () => {
    await renderPage(<UserInfo name={mockName} coin={mockCoin} />);
    const userInfoContainer = screen.getByTestId('userInfo');
    const modal = screen.getByTestId('modal');

    // レンダリング時、modalは閉じた状態
    expect(modal).toHaveClass(styles.close);
    expect(modal).not.toHaveClass(styles.open);

    // クリックするとmodalが開く
    fireEvent.click(userInfoContainer);
    expect(modal).toHaveClass(styles.open);
    expect(modal).not.toHaveClass(styles.close);

    // 再びクリックするとmodalが閉じる
    fireEvent.click(userInfoContainer);
    expect(modal).toHaveClass(styles.close);
    expect(modal).not.toHaveClass(styles.open);
  });

  it('renders UserInfo correctly and toggles logOut button on userInfoContainer click', async () => {
    await renderPage(<UserInfo name={mockName} coin={mockCoin} />);
    const userInfoContainer = screen.getByTestId('userInfo');
    expect(userInfoContainer).toBeInTheDocument();

    fireEvent.click(userInfoContainer);
    const logoutButton = await screen.findByText('Log out');
    expect(logoutButton).toBeInTheDocument();
  });

  it('signs out the user when logout button is clicked', async () => {
    const router = await renderPage(<UserInfo name={mockName} coin={mockCoin} />);
    const userInfoContainer = screen.getByTestId('userInfo');

    fireEvent.click(userInfoContainer);
    const logoutButton = await screen.findByText('Log out');
    fireEvent.click(logoutButton);

    await waitFor(() => {
      expect(fetch).toHaveBeenCalledWith('/api/v1/session', { method: 'DELETE' });
      expect(router.state.location.pathname).toBe('/login');
    });
  });

  it('stays on the page when the log out fails', async () => {
    vi.stubGlobal('fetch', vi.fn(() => Promise.resolve(new Response(null, { status: 401 }))));
    const router = await renderPage(<UserInfo name={mockName} coin={mockCoin} />);
    fireEvent.click(screen.getByText('Log out'));

    await waitFor(() => expect(fetch).toHaveBeenCalled());
    expect(router.state.location.pathname).toBe('/');
  });
});
