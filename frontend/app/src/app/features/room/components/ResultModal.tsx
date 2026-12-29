import styles from "@/app/features/room/components/ExitConfirmModal.module.scss";
import { getRouteApi, useNavigate } from "@tanstack/react-router";
import Image from "@/app/components/elements/Image";
import CountUp from "react-countup";

const route = getRouteApi("/");

export default function ResultModal() {
  const navigate = useNavigate();
  const { time, coin: earnCoin, prevCoin } = route.useSearch();
  const isOpen = time !== undefined && earnCoin !== undefined && prevCoin !== undefined;

  const closeModal = async () => {
    await navigate({ to: "/", replace: true });
    window.location.reload();
  };

  if (!isOpen) return null;
  return (
    <div className={styles.container} onClick={() => closeModal()}>
      <div className={styles.modal}>
        <h2>お疲れさまでした！</h2>
        <div className={styles.score}>
          <div className={styles.coinContainer}>
            <h3>所持コイン</h3>
            <div className={styles.coinScore}>
              <Image
                className={styles.coin}
                src="/coin_icon.png"
                width={30}
                height={30}
                alt="coin"
              ></Image>
              <div className={styles.coin}>
                <CountUp
                  start={prevCoin}
                  end={earnCoin + prevCoin}
                  delay={2}
                  duration={1.5}
                />
              </div>
              <span className={styles.unit}></span>
              <div className={styles.addCoin}>
                +{" "}
                <CountUp start={earnCoin} end={0} delay={2} duration={1.5} />
              </div>
            </div>
          </div>
        </div>
        <div className={styles.buttonContainer}>
          <button
            className={styles.cancelButton}
            onClick={() => closeModal()}
          >
            閉じる
          </button>
        </div>
      </div>
    </div>
  );
}
