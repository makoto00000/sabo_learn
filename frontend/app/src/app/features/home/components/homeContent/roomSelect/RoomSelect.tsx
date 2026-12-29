import { Link } from "@tanstack/react-router";
import styles from "./RoomSelect.module.scss";
import Image from "@/app/components/elements/Image";

export default function RoomSelect() {

  return (
    <div className={styles.selectContainer}>
      <div className={styles.solo} id={"solo"}>
        <Link to="/soloroom">
          <Image
            className={styles.soloImage}
            src="/solo.png"
            width={320}
            height={320}
            sizes="100vw"
            style={{
              maxWidth: 230,
              height: "auto",
            }}
            priority
            alt="solo"
          ></Image>
          <p className={`${styles.roomName} ${styles.roomNameSolo}`}>
            Solo Room
          </p>
        </Link>
      </div>
      <div className={styles.multi} id={"multi"}>
        <Link to="/multiroom">
          <Image
            className={styles.multiImage}
            src="/multi.png"
            width={320}
            height={320}
            sizes="100vw"
            style={{
              maxWidth: 230,
              height: "auto",
            }}
            priority
            alt="multi"
          ></Image>
          <p className={styles.roomName}>Multi Room</p>
        </Link>
      </div>
  </div>
  );
}
