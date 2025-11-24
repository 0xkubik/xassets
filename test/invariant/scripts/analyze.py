import json
import glob
import os
import pandas as pd
import matplotlib.pyplot as plt
import matplotlib.dates as mdates
from datetime import datetime

# Настройки
JSON_DIR = 'test/invariant/reports/json/'
OUTPUT_DIR = 'test/invariant/reports/charts/'
WAD = 1e18

if not os.path.exists(OUTPUT_DIR):
    os.makedirs(OUTPUT_DIR)

def load_data():
    strategies = []
    files = glob.glob(f"{JSON_DIR}*.json")
    
    print(f"Found {len(files)} strategy reports.")
    
    for f in files:
        with open(f, 'r') as file:
            data = json.load(file)
            # Обычно в файле массив, берем первый элемент если это так
            if isinstance(data, list):
                data = data[0]
            
            name = data['summary']['strategyParams']['name']
            ticks = data['ticks']
            
            # Преобразуем тики в DataFrame
            df = pd.DataFrame(ticks)
            
            # Конвертация типов
            df['timestamp'] = pd.to_numeric(df['timestamp'])
            df['datetime'] = pd.to_datetime(df['timestamp'], unit='s')
            
            # Нормализация (Wei -> Ether)
            cols_to_normalize = [
                'protocolRevenue', 'liquidityProviderRevenue', 
                'collateralTVL', 'syntheticAssetsTVL', 'avgHF', 'minHealthFactor'
            ]
            
            for col in cols_to_normalize:
                if col in df.columns:
                    # Сначала конвертируем в float (поддерживает большие числа, теряя точность в младших разрядах, что OK для графиков)
                    # Используем .astype(float) вместо pd.to_numeric, так как он лучше работает с большими строками
                    df[col] = df[col].astype(float) / WAD
            
            # PPS имеет другую точность или базу, но допустим тоже 1e18 для простоты, 
            # или оставим как есть если это уже float. Обычно PPS ~ 1.0
            if 'pps' in df.columns:
                df['pps'] = df['pps'].astype(float) / WAD

            strategies.append({
                'name': name,
                'df': df,
                'summary': data['summary']
            })
            
    return strategies

def plot_metric(strategies, metric_col, title, ylabel, filename):
    plt.figure(figsize=(12, 6))
    
    for s in strategies:
        df = s['df']
        plt.plot(df['datetime'], df[metric_col], label=s['name'], linewidth=2)
    
    plt.title(title)
    plt.ylabel(ylabel)
    plt.xlabel('Time')
    plt.legend()
    plt.grid(True, which='both', linestyle='--', linewidth=0.5)
    
    # Форматирование оси X
    plt.gca().xaxis.set_major_formatter(mdates.DateFormatter('%Y-%m-%d'))
    plt.gcf().autofmt_xdate()
    
    plt.savefig(f"{OUTPUT_DIR}{filename}.png")
    print(f"Saved chart: {filename}.png")
    plt.close()

def calculate_score(strategy):
    """
    Алгебраический поиск оптимальной стратегии.
    Пример формулы: Score = (Доходность * Эффективность) / Риск
    """
    df = strategy['df']
    summary = strategy['summary']
    
    # 1. Доходность (Revenue Growth)
    total_revenue = df['protocolRevenue'].iloc[-1] + df['liquidityProviderRevenue'].iloc[-1]
    
    # 2. Эффективность (Utilization = Synthetic / Collateral)
    # Берем среднюю утилизацию
    df['utilization'] = df['syntheticAssetsTVL'] / df['collateralTVL']
    avg_utilization = df['utilization'].mean()
    
    # 3. Риск (Обратно пропорционален минимальному HF)
    # Если HF падает низко, риск растет.
    # Используем minHealthFactor если есть, иначе avgHF
    hf_col = 'minHealthFactor' if 'minHealthFactor' in df.columns else 'avgHF'
    min_hf = df[hf_col].min()
    
    # Штраф за риск: если HF < 1.1, скор сильно падает
    risk_penalty = 1.0
    if min_hf < 1.1:
        risk_penalty = 10.0 # Сильный штраф
    elif min_hf < 1.5:
        risk_penalty = 2.0
        
    # Итоговая формула (пример)
    # Score = Revenue * AvgUtilization * MinHF
    # Можно настроить веса
    score = (total_revenue * avg_utilization * min_hf) / risk_penalty
    
    return {
        'name': strategy['name'],
        'score': score,
        'total_revenue': total_revenue,
        'avg_utilization': avg_utilization,
        'min_hf': min_hf
    }

def main():
    strategies = load_data()
    
    if not strategies:
        print("No strategies found.")
        return

    # 1. Строим графики
    plot_metric(strategies, 'collateralTVL', 'Collateral TVL Growth', 'USD', 'collateral_tvl')
    plot_metric(strategies, 'syntheticAssetsTVL', 'Synthetic Assets (Debt) TVL', 'USD', 'synthetic_tvl')
    plot_metric(strategies, 'protocolRevenue', 'Protocol Revenue', 'USD', 'protocol_revenue')
    plot_metric(strategies, 'avgHF', 'Average Health Factor (Risk)', 'HF', 'avg_hf')
    plot_metric(strategies, 'pps', 'Price Per Share (LP Value)', 'PPS', 'pps')
    
    # 2. Считаем эффективность
    scores = []
    for s in strategies:
        scores.append(calculate_score(s))
    
    # Вывод результатов
    scores_df = pd.DataFrame(scores)
    scores_df = scores_df.sort_values('score', ascending=False)
    
    print("\n=== STRATEGY RANKING ===")
    print(scores_df.to_string(index=False))
    
    # Сохраняем отчет в CSV
    scores_df.to_csv(f"{OUTPUT_DIR}ranking.csv", index=False)

if __name__ == "__main__":
    main()