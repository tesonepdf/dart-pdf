package dev.milanko.dart_pdf_editor_app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

import androidx.core.app.NotificationCompat;

// Tiene viva l'app mentre stampa i fogli uno alla volta con la pausa: si puo' passare ad altre
// app o spegnere lo schermo senza fermare la stampa. La notifica dice a che foglio e' arrivata e,
// alla fine, se e' finita o si e' interrotta.
public class StampaService extends Service {
    private static final String CANALE = "stampa_fogli";
    private static final String CANALE_FINE = "stampa_fogli_fine";
    private static final int ID = 0x0B01;
    private static final int ID_FINE = 0x0B02;
    private static volatile boolean attivo = false;
    private static String ultimo = "";
    private PowerManager.WakeLock sveglia;

    public static void avvia(Context c) {
        attivo = true;
        ultimo = "Preparo la stampa…";
        c.getSystemService(NotificationManager.class).cancel(ID_FINE);
        try {
            Intent i = new Intent(c, StampaService.class);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) c.startForegroundService(i);
            else c.startService(i);
        } catch (Exception e) {
            attivo = false; // Android rifiuta il servizio: la stampa va avanti finche' l'app e' aperta
        }
    }

    public static void ferma(Context c) {
        attivo = false;
        c.stopService(new Intent(c, StampaService.class));
    }

    public static void aggiorna(Context c, String testo) {
        if (!attivo || testo == null || testo.equals(ultimo)) return;
        ultimo = testo;
        c.getSystemService(NotificationManager.class).notify(ID, corso(c, testo));
    }

    public static void fine(Context c, String titolo, String testo) {
        ferma(c);
        canale(c, CANALE_FINE, "Stampa a fogli: esito", NotificationManager.IMPORTANCE_HIGH);
        c.getSystemService(NotificationManager.class).notify(ID_FINE,
                base(c, CANALE_FINE)
                        .setSmallIcon(android.R.drawable.ic_dialog_info)
                        .setContentTitle(titolo)
                        .setContentText(testo)
                        .setAutoCancel(true)
                        .build());
    }

    private static void canale(Context c, String id, String nome, int importanza) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        c.getSystemService(NotificationManager.class)
                .createNotificationChannel(new NotificationChannel(id, nome, importanza));
    }

    private static NotificationCompat.Builder base(Context c, String id) {
        NotificationCompat.Builder b = new NotificationCompat.Builder(c, id);
        Intent apri = c.getPackageManager().getLaunchIntentForPackage(c.getPackageName());
        if (apri != null) {
            b.setContentIntent(PendingIntent.getActivity(c, 0, apri,
                    PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
        }
        return b;
    }

    private static Notification corso(Context c, String testo) {
        canale(c, CANALE, "Stampa a fogli", NotificationManager.IMPORTANCE_LOW);
        return base(c, CANALE)
                .setSmallIcon(android.R.drawable.ic_menu_upload)
                .setContentTitle("Stampa a fogli")
                .setContentText(testo)
                .setStyle(new NotificationCompat.BigTextStyle().bigText(testo))
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .build();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
        sveglia = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, getPackageName() + ":stampa");
        sveglia.setReferenceCounted(false);
        sveglia.acquire(4L * 60L * 60L * 1000L);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, corso(this, ultimo), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        } else {
            startForeground(ID, corso(this, ultimo));
        }
        if (!attivo) stopSelf();
        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        if (sveglia != null && sveglia.isHeld()) sveglia.release();
        super.onDestroy();
    }
}
