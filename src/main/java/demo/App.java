package demo;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.io.OutputStream;
import java.io.UnsupportedEncodingException;
import java.net.InetSocketAddress;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.Executors;

public final class App {
    static int decision(boolean enabled) {
        if (enabled) {
            return 1;
        }
        return 2;
    }

    static int add(int left, int right) {
        return left + right;
    }

    public static void main(String[] args) throws IOException {
        int port = args.length > 0
                ? Integer.parseInt(args[0])
                : Integer.parseInt(System.getenv().getOrDefault("PORT", "8080"));
        decision(true);

        HttpServer server = HttpServer.create(new InetSocketAddress("0.0.0.0", port), 0);
        server.createContext("/health", exchange -> respond(exchange, 200, "ok"));
        server.createContext("/hello", exchange -> {
            String name = query(exchange).getOrDefault("name", "utest");
            respond(exchange, 200, "hello, " + name);
        });
        server.createContext("/decision", exchange -> {
            boolean flag = Boolean.parseBoolean(query(exchange).getOrDefault("flag", "false"));
            respond(exchange, 200, Integer.toString(decision(flag)));
        });
        server.createContext("/sum", exchange -> {
            Map<String, String> params = query(exchange);
            try {
                int left = Integer.parseInt(params.getOrDefault("a", "0"));
                int right = Integer.parseInt(params.getOrDefault("b", "0"));
                respond(exchange, 200, Integer.toString(add(left, right)));
            } catch (NumberFormatException error) {
                respond(exchange, 400, "a and b must be integers");
            }
        });
        server.setExecutor(Executors.newFixedThreadPool(4));
        server.start();
        System.out.println("java-cover-demo listening on " + port);
    }

    private static Map<String, String> query(HttpExchange exchange) {
        Map<String, String> params = new HashMap<>();
        String raw = exchange.getRequestURI().getRawQuery();
        if (raw == null || raw.isEmpty()) {
            return params;
        }
        for (String item : raw.split("&")) {
            int index = item.indexOf('=');
            String key = index < 0 ? item : item.substring(0, index);
            String value = index < 0 ? "" : item.substring(index + 1);
            params.put(decode(key), decode(value));
        }
        return params;
    }

    private static String decode(String value) {
        try {
            return URLDecoder.decode(value, "UTF-8");
        } catch (UnsupportedEncodingException error) {
            throw new IllegalStateException("当前运行环境不支持 UTF-8", error);
        }
    }

    private static void respond(HttpExchange exchange, int status, String body) throws IOException {
        byte[] data = body.getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
        exchange.sendResponseHeaders(status, data.length);
        try (OutputStream output = exchange.getResponseBody()) {
            output.write(data);
        } finally {
            exchange.close();
        }
    }
}
