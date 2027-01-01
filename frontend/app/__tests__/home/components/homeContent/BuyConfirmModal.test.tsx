import { screen } from '@testing-library/react';
import { renderPage } from "../../../render";
import BuyConfirmModal from '@/app/features/home/components/homeContent/shop/BuyConfirmModal';
import type { Music, Wallpaper } from '@/app/types/User';

describe('BuyConfirmModal', () => {
  const wallpaper: Wallpaper = { id: 1, title: '夜の海', src: 'sea.jpg', price: 500 };
  const music: Music = {
    id: 2,
    title: '朝の歌',
    artist: 'サボ',
    image: 'morning.jpg',
    src: 'morning.mp3',
    price: 300,
    ref: null,
  };

  it('shows the wallpaper title when coins are short and no music is selected', async () => {
    await renderPage(
      <BuyConfirmModal
        closeModal={() => {}}
        itemType="background"
        wallpaper={wallpaper}
        music={null}
        userCoin={100}
        itemPrice={wallpaper.price}
      />
    );

    expect(screen.getByText('「夜の海」を買うには、所持コインが不足しています')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: '購入' })).toBeDisabled();
  });

  it('shows the wallpaper title even when a music is still selected', async () => {
    await renderPage(
      <BuyConfirmModal
        closeModal={() => {}}
        itemType="background"
        wallpaper={wallpaper}
        music={music}
        userCoin={100}
        itemPrice={wallpaper.price}
      />
    );

    expect(screen.getByText('「夜の海」を買うには、所持コインが不足しています')).toBeInTheDocument();
    expect(screen.queryByText(/朝の歌/)).not.toBeInTheDocument();
  });

  it('shows the music title when coins are short', async () => {
    await renderPage(
      <BuyConfirmModal
        closeModal={() => {}}
        itemType="music"
        wallpaper={null}
        music={music}
        userCoin={100}
        itemPrice={music.price}
      />
    );

    expect(screen.getByText('「朝の歌」を買うには、所持コインが不足しています')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: '購入' })).toBeDisabled();
  });

  it('shows the warning without a title when no item is selected', async () => {
    await renderPage(
      <BuyConfirmModal
        closeModal={() => {}}
        itemType="background"
        wallpaper={null}
        music={null}
        userCoin={100}
        itemPrice={500}
      />
    );

    expect(screen.getByText('所持コインが不足しています')).toBeInTheDocument();
  });
});
