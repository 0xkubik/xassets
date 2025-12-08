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

import sys
import numpy as np

def load_data(run_index=0):
    strategies = []
    files = glob.glob(f"{JSON_DIR}*.json")
    
    print(f"Found {len(files)} strategy reports.")
    
    for f in files:
        with open(f, 'r') as file:
            data = json.load(file)
            # Если в файле массив, берем элемент по индексу run_index
            if isinstance(data, list):
                if len(data) > run_index:
                    data = data[run_index]
                else:
                    print(f"Warning: Run index {run_index} out of range for {f}. Using last run.")
                    data = data[-1]
            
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
            
            # Расчет эффективности капитала (Capital Efficiency)
            if 'syntheticAssetsTVL' in df.columns and 'collateralTVL' in df.columns:
                df['capitalEfficiency'] = df.apply(
                    lambda row: row['syntheticAssetsTVL'] / row['collateralTVL'] if row['collateralTVL'] > 0 else 0, 
                    axis=1
                )

            strategies.append({
                'name': name,
                'df': df,
                'summary': data['summary']
            })
            
    return strategies

import matplotlib.ticker as ticker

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
    
    # Отключаем научную нотацию (1e7 и т.д.) и используем обычные числа
    if metric_col == 'pps' or metric_col == 'capitalEfficiency' or metric_col == 'euclideanScore':
        # Для PPS и Capital Efficiency показываем 4 знака после запятой
        plt.gca().yaxis.set_major_formatter(ticker.StrMethodFormatter('{x:,.4f}'))
    else:
        # Для остальных метрик (большие числа) - без дробной части
        plt.gca().yaxis.set_major_formatter(ticker.StrMethodFormatter('{x:,.0f}'))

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

def generate_markdown_report(scores_df):
    """
    Генерирует Markdown файл со ссылками на графики и таблицей рейтинга.
    """
    md_content = "# Strategy Analysis Report\n\n"
    
    # 1. Рейтинг стратегий
    md_content += "## Strategy Ranking\n\n"
    md_content += "| Rank | Name | Score | Total Revenue (ETH) | Avg Utilization | Min HF |\n"
    md_content += "|------|------|-------|-------------------|----------------|--------|\n"
    
    for i, row in scores_df.iterrows():
        md_content += f"| {i+1} | {row['name']} | {row['score']:.2f} | {row['total_revenue']:,.2f} | {row['avg_utilization']:.4f} | {row['min_hf']:.4f} |\n"
    
    md_content += "\n"
    
    # 2. Графики
    md_content += "## Charts\n\n"
    
    charts = [
        ("Strategy Performance (Weighted Euclidean Norm)", "euclidean_score.png"),
        ("Collateral TVL Growth", "collateral_tvl.png"),
        ("Synthetic Assets (Debt) TVL", "synthetic_tvl.png"),
        ("Protocol Revenue", "protocol_revenue.png"),
        ("Average Health Factor (Risk)", "avg_hf.png"),
        ("Price Per Share (LP Value)", "pps.png"),
        ("Capital Efficiency", "capital_efficiency.png")
    ]
    
    for title, filename in charts:
        md_content += f"### {title}\n"
        md_content += f"![{title}]({filename})\n\n"
        
    with open(f"{OUTPUT_DIR}report.md", "w") as f:
        f.write(md_content)
        
    print(f"\nMarkdown report saved to: {OUTPUT_DIR}report.md")

def calculate_euclidean_score(strategies):
    """
    Рассчитывает взвешенную Евклидову норму вектора метрик для каждого момента времени.
    """
    # 1. Настройки метрик и весов
    # metric_name -> weight
    metrics_config = {
        'avgHF': 0.50,
        'capitalEfficiency': 0.20,
        'pps': 0.15,
        'protocolRevenue': 0.15
    }
    
    metrics = list(metrics_config.keys())
    weights = np.array([metrics_config[m] for m in metrics])
    
    # 2. Объединяем данные всех стратегий для нахождения глобальных Min/Max
    # Это нужно, чтобы нормализовать данные относительно ВСЕХ экспериментов, а не каждого по отдельности
    all_data_list = []
    for s in strategies:
        # Убедимся, что нужные колонки есть
        available_metrics = [m for m in metrics if m in s['df'].columns]
        if len(available_metrics) != len(metrics):
            print(f"Warning: Strategy {s['name']} missing metrics. Have: {available_metrics}, Expected: {metrics}")
            return
            
        all_data_list.append(s['df'][metrics])
        
    all_data = pd.concat(all_data_list)
    
    min_vals = all_data.min()
    max_vals = all_data.max()
    
    # Избегаем деления на ноль
    ranges = max_vals - min_vals
    ranges[ranges == 0] = 1.0 
    
    for s in strategies:
        df = s['df']
        
        # 3. Нормализация (Min-Max scaling) -> значения [0, 1]
        df_norm = (df[metrics] - min_vals) / ranges
        
        # 4. Применяем веса: умножаем нормализованное значение на вес
        # weighted_x = x_norm * weight
        df_weighted = df_norm * weights
        
        # 5. Расчет Евклидовой нормы: sqrt(sum(weighted_x_i^2))
        s['df']['euclideanScore'] = np.sqrt((df_weighted**2).sum(axis=1))

def main():
    # Получаем индекс прогона из аргументов командной строки
    run_index = 0
    if len(sys.argv) > 1:
        try:
            run_index = int(sys.argv[1])
            print(f"Using run index: {run_index}")
        except ValueError:
            print("Invalid run index provided. Using default 0.")

    strategies = load_data(run_index)
    
    if not strategies:
        print("No strategies found.")
        return

    # 1. Считаем Евклидову норму
    calculate_euclidean_score(strategies)

    # 2. Строим графики
    plot_metric(strategies, 'collateralTVL', 'Collateral TVL Growth', 'USD', 'collateral_tvl')
    plot_metric(strategies, 'syntheticAssetsTVL', 'Synthetic Assets (Debt) TVL', 'USD', 'synthetic_tvl')
    plot_metric(strategies, 'protocolRevenue', 'Protocol Revenue', 'USD', 'protocol_revenue')
    plot_metric(strategies, 'avgHF', 'Average Health Factor (Risk)', 'HF', 'avg_hf')
    plot_metric(strategies, 'pps', 'Price Per Share (LP Value)', 'PPS', 'pps')
    plot_metric(strategies, 'capitalEfficiency', 'Capital Efficiency', 'Ratio', 'capital_efficiency')
    plot_metric(strategies, 'euclideanScore', 'Strategy Performance (Weighted Euclidean Norm)', 'Score', 'euclidean_score')
    
    # 3. Считаем эффективность (старый метод, можно оставить для сравнения)
    scores = []
    for s in strategies:
        scores.append(calculate_score(s))
    
    # Вывод результатов
    scores_df = pd.DataFrame(scores)
    scores_df = scores_df.sort_values('score', ascending=False)
    
    print("\n=== STRATEGY RANKING ===")
    print(scores_df.to_string(index=False))
    
    # Генерируем Markdown отчет
    generate_markdown_report(scores_df)
    
if __name__ == "__main__":
    main()